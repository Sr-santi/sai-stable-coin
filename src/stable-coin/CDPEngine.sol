// SPDX-License-Identifier: AGPL-3.0-or-later

// original soruce: https://github.com/sky-ecosystem/dss/blob/master/src/vat.sol
/// vat.sol -- Dai CDP database

pragma solidity ^0.8.24;

import {Auth} from "../lib/Auth.sol";
import {CircuitBreaker} from "../lib/CircuitBreaker.sol";
import {Math, RAY} from "../lib/Math.sol";

contract CDPEngine is Auth, CircuitBreaker {
    // --- Data ---
    // original name: Ilk
    // State and setting for a collateral type
    struct Collateral {
        // Art - Total Normalised Debt [wad]
        // di = delta debt at time i
        // ri = rate_acc at time i
        // Art = sum(di/ri)
        uint256 debt;
        // rate - Accumulated Rates [ray]
        uint256 rate_acc;
        // spot - Price with Safety Margin [ray]
        // (only admin should change this value)
        uint256 spot;
        // line - Debt Ceiling [rad] (maximum debt that can be taken out for this collateral)
        // (only admin should change this value)
        uint256 max_debt;
        // dust - Urn Debt Floor [rad]
        // (only admin should change this value)
        uint256 min_debt;
    }

    // Urn - vault (CDP)
    struct Position {
        // ink - Locked Collateral [wad]
        uint256 collateral;
        // art - Normalised Debt [wad]
        uint256 debt;
    }

    // ilks: id => collateral
    mapping(bytes32 => Collateral) public collaterals;
    // urns: id => user => position
    mapping(bytes32 => mapping(address => Position)) public positions;

    // Total Debt Ceiling  [rad]
    uint256 public sys_max_debt;
    // Total debt (coin) issued [rad]
    uint256 public sys_debt;

    // owner => user => 0 | 1 (if user can modify owner's account)
    mapping(address => mapping(address => uint256)) public can;
    // collateral_type => user => balance of collateral [wad = 1e18]
    mapping(bytes32 => mapping(address => uint256)) public gem;
    // user => amount of coin [rad = 1e45]
    mapping(address => uint256) public coin;

    // sin: user => amount of unbacked debt [rad]
    mapping(address => uint256) public unbacked_debts;

    // vice: Total Unbacked Dai  [rad]
    uint256 public sys_unbacked_debt;

    /**
     * @dev Authorize a user to modify the owner's account
     * @param usr User to grant the permission to
     * @notice original name: hope
     */
    function allow_account_modification(address usr) external {
        can[msg.sender][usr] = 1;
    }

    /**
     * @dev Deny a user to modify the owner's account
     * @param usr User to deny the permission to
     * @notice original name: nope
     */
    function deny_account_modification(address usr) external {
        can[msg.sender][usr] = 0;
    }

    /**
     * @dev Check if the user is authorized to modify the owner's account
     * @param owner Owner address
     * @param usr User to check the permission for
     * @return bool Whether the user can modify the owner's account
     * @notice original name: wish
     */
    function can_modify_account(address owner, address usr) internal view returns (bool) {
        return (owner == usr) || (can[owner][usr] == 1);
    }

    // --- Administration ---
    /**
     * @dev Initialize a new collateral type
     * @param col_type Collateral type
     */
    function init(bytes32 col_type) external auth {
        require(collaterals[col_type].rate_acc == 0, "CDPEngine/col_type-already-init");
        // in units of RAY (1e27)
        collaterals[col_type].rate_acc = RAY;
    }

    /**
     * @dev Set the value for the system maximum debt
     * @param key "sys_max_debt"
     * @param value Value to set
     * @notice original source code name: file
     */
    function set(bytes32 key, uint256 value) external auth not_stopped {
        if (key == "sys_max_debt") sys_max_debt = value;
        else revert("CDPEngine/unrecognized-key");
    }

    /**
     * @dev allow admin to set sensitive values for a collateral type
     * @notice overload function for set
     * @param col_type Collateral type
     * @param key Key to set "spot", "max_debt", "min_debt"
     * @param value Value to set
     * @notice original source code name: file
     */
    function set(bytes32 col_type, bytes32 key, uint256 value) external auth not_stopped {
        if (key == "spot") collaterals[col_type].spot = value;
        else if (key == "max_debt") collaterals[col_type].max_debt = value;
        else if (key == "min_debt") collaterals[col_type].min_debt = value;
        else revert("CDPEngine/unrecognized-key");
    }

    function stop() external auth {
        _stop();
    }

    // --- Fungibility ---
    /**
     * @dev Modify the collateral balance of the user for the given collateral_type
     * @param col_type Collateral type
     * @param user User address to update the collateral balance for
     * @param wad amount with 18 decimals
     * @notice only callable by authorized addresses
     * @notice original source code name: slip
     */
    function modify_collateral_balance(bytes32 col_type, address user, int256 wad) external auth {
        gem[col_type][user] = Math.add(gem[col_type][user], wad);
    }

    // function flux(bytes32 ilk, address src, address dst, uint256 wad) external {
    //     require(wish(src, msg.sender), "Vat/not-allowed");
    //     gem[ilk][src] = _sub(gem[ilk][src], wad);
    //     gem[ilk][dst] = _add(gem[ilk][dst], wad);
    // }

    /**
     * @dev Transfer coin from one user to another
     * @param src Source address
     * @param dst Destination address
     * @param rad Amount of coin to transfer in RAD units (1e45)
     * @notice only callable by authorized addresses or owners of the account
     */
    function transfer_coin(address src, address dst, uint256 rad) external {
        require(can_modify_account(src, msg.sender), "CDPEngine/not-allowed");
        // update balances
        coin[src] -= rad;
        coin[dst] += rad;
    }

    // // --- CDP Manipulation ---
    // frob - modify a CDP
    // frob(i, u, v, w, dink, dart)
    // modify the CDP for user u
    // using gem (collateral with identifier i) from user v
    // and creating coin for user w
    // dink: change in the amount of collateral
    // dart: change in the amount of debt
    /**
     * @dev Modify the CDP for a user, allowing to borrow coin, add, unlock collateral and repay coin
     * @param col_type_id collateral identifier
     * @param cdp address that maps to CDP
     * @param gem_src source address of gem (collateral) to modify
     * @param coin_dst destination of coin
     * @param delta_collateral delta collateral (+, -)
     * @param delta_debt delta debt (+, -) -> normalised delta debt
     */
    function modify_cdp(
        // i: collateral type id
        bytes32 col_type_id,
        // u: address that maps to CDP
        address cdp,
        // v: source address of gem (collateral) to modify
        address gem_src,
        // w: destination of coin
        address coin_dst,
        // dink: delta collateral (+, -)
        int256 delta_collateral,
        // dart: delta debt (+, -) -> normalised delta debt
        int256 delta_debt
    ) external not_stopped {
        Position memory position = positions[col_type_id][cdp];
        Collateral memory collateral = collaterals[col_type_id];
        // ilk has been initialised
        require(collateral.rate_acc != 0, "CDPEngine/collateral-not-init");

        position.collateral = Math.add(position.collateral, delta_collateral);
        position.debt = Math.add(position.debt, delta_debt);
        collateral.debt = Math.add(collateral.debt, delta_debt);

        // dtab: amount of coin that is going to be added to sys_debt
        // coin [rad] = rate_acc [ray] * delta_debt [wad]
        int256 delta_coin = Math.mul(collateral.rate_acc, delta_debt);
        // tab: total amount of debt (coin) that is locked in the CDP [rad]
        uint256 coin_debt = collateral.rate_acc * position.debt;

        // update total debt issued
        sys_debt = Math.add(sys_debt, delta_coin);

        // either debt has decreased, or debt ceilings are not exceeded
        require(
            delta_debt <= 0
                || (collateral.debt * collateral.rate_acc <= collateral.max_debt && sys_debt <= sys_max_debt),
            "CDPEngine/ceiling-exceeded"
        );
        // position is either less risky than before, or it is safe
        require(
            // debt has decreased, or collateral has increased
            (delta_debt <= 0 && delta_collateral >= 0) || 
                // debt is less that safety margin
                coin_debt <= position.collateral * collateral.spot,
            "CDPEngine/not-safe"
        );

        // position is either more safe, or the owner consents
        require(
            // debt has decreased, or collateral has increased
            (delta_debt <= 0 && delta_collateral >= 0) || can_modify_account(cdp, msg.sender),
            "CDPEngine/not-allowed-cdp"
        );
        // collateral src consents
        require(
            // collateral has decreased and removed from gem_src
            delta_collateral <= 0 || can_modify_account(gem_src, msg.sender),
            "CDPEngine/not-allowed-gem_src"
        );
        // debt dst consents
        require(
            // if delta_debt is negative, we need permission to modify the coin_dst account
            // if delta_debt is positive, we don't need approval from the coin_dst account
            delta_debt >= 0 || can_modify_account(coin_dst, msg.sender),
            "CDPEngine/not-allowed-coin_dst"
        );

        // position has no debt, or debt is greater than the minimum debt
        require(position.debt == 0 || coin_debt >= collateral.min_debt, "CDPEngine/debt-below-minimum");

        // Moving collateral from gem_src to cdp, hence opposite sign
        // lock collateral -> - gem, + position (delta_debt >= 0)
        // free collateral -> + gem, - position (delta_debt <= 0)
        gem[col_type_id][gem_src] = Math.sub(gem[col_type_id][gem_src], delta_collateral);
        // Moving debt to coin_dst, hence same sign
        coin[coin_dst] = Math.add(coin[coin_dst], delta_coin);

        positions[col_type_id][cdp] = position;
        collaterals[col_type_id] = collateral;
    }

    // --- CDP Fungibility ---
    // function fork(
    //     bytes32 ilk,
    //     address src,
    //     address dst,
    //     int dink,
    //     int dart
    // ) external {
    //     Urn storage u = urns[ilk][src];
    //     Urn storage v = urns[ilk][dst];
    //     Ilk storage i = ilks[ilk];

    //     u.ink = _sub(u.ink, dink);
    //     u.art = _sub(u.art, dart);
    //     v.ink = _add(v.ink, dink);
    //     v.art = _add(v.art, dart);

    //     uint utab = _mul(u.art, i.rate);
    //     uint vtab = _mul(v.art, i.rate);

    //     // both sides consent
    //     require(
    //         both(wish(src, msg.sender), wish(dst, msg.sender)),
    //         "Vat/not-allowed"
    //     );

    //     // both sides safe
    //     require(utab <= _mul(u.ink, i.spot), "Vat/not-safe-src");
    //     require(vtab <= _mul(v.ink, i.spot), "Vat/not-safe-dst");

    //     // both sides non-dusty
    //     require(either(utab >= i.dust, u.art == 0), "Vat/dust-src");
    //     require(either(vtab >= i.dust, v.art == 0), "Vat/dust-dst");
    // }
    // // --- CDP Confiscation ---
    /**
     * @dev Confiscate collateral from a CDP and transfer it to the gem_dst address / liquidate a CDP
     * @param col_type Collateral type identifier
     * @param cdp address that maps to CDP
     * @param gem_dst address to transfer the collateral to
     * @param debt_dst address to transfer the debt to
     * @param delta_col delta collateral (+, -)
     * @param delta_debt delta debt (+, -) -> normalised delta debt
     * @notice only callable by authorized addresses
     * @notice original source code name: grab
     */
    function liquidate_cdp(
        // i
        bytes32 col_type,
        // u
        address cdp,
        // v
        address gem_dst,
        // w
        address debt_dst,
        // dink
        int256 delta_col,
        // dart
        int256 delta_debt
    ) external auth {
        Position storage pos = positions[col_type][cdp];
        Collateral storage col = collaterals[col_type];

        // note: inside the dog contract, this function is called and the delta_debt and delta_collateral are negative
        pos.collateral = Math.add(pos.collateral, delta_col);
        pos.debt = Math.add(pos.debt, delta_debt);
        col.debt = Math.add(col.debt, delta_debt);

        int256 delta_coin = Math.mul(col.rate_acc, delta_debt);

        gem[col_type][gem_dst] = Math.sub(gem[col_type][gem_dst], delta_col);
        unbacked_debts[debt_dst] = Math.sub(unbacked_debts[debt_dst], delta_coin);
        sys_unbacked_debt = Math.sub(sys_unbacked_debt, delta_coin);
    }

    // // --- Settlement ---
    /**
     * @dev repay unbacked debt by substracting the coin amount and the unbacked debt of msg.sender
     * @param rad amount in RAD units (1e45)
     * @notice original source code name: heal
     */
    function burn(uint256 rad) external {
        address user = msg.sender;
        unbacked_debts[user] -= rad;
        coin[user] -= rad;
        sys_unbacked_debt -= rad;
        sys_debt -= rad;
    }

    /**
     * @dev mint Coin to coin_dst and unbacked debt to debt_dst
     * @param debt_dst address that will receive the unbacked debt
     * @param coin_dst address that will receive the coin
     * @param rad amount in RAD units (1e45)
     * @notice original source code name: suck
     */
    function mint(address debt_dst, address coin_dst, uint256 rad) external auth {
        unbacked_debts[debt_dst] += rad;
        coin[coin_dst] += rad;
        sys_unbacked_debt += rad;
        sys_debt += rad;
    }

    // // --- Rates ---
    /**
     * @dev Updates the rate_acc for a collateral type and updates the total debt issued
     * @param col_type Collateral type
     * @param coin_dst address that will receive the interests of the repaid coin borrowed from the CDP
     * @param delta_rate_acc delta in the rate_acc (+,-)
     * @notice original source code name: fold
     * @notice coin_dst is defined as vow contract address (it receives the profit or the loss)
     */
    function update_rate_acc(bytes32 col_type, address coin_dst, int256 delta_rate_acc) external auth not_stopped {
        Collateral storage col = collaterals[col_type];
        // note: using custom math library to manage different data types
        col.rate_acc = Math.add(col.rate_acc, delta_rate_acc);
        // coin [rad] = debt [wad] * rate_acc [ray]
        int256 delta_coin = Math.mul(col.debt, delta_rate_acc);
        coin[coin_dst] = Math.add(coin[coin_dst], delta_coin);
        // note: updating total debt issued
        sys_debt = Math.add(sys_debt, delta_coin);
    }
}

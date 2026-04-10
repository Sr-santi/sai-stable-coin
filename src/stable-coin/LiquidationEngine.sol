// SPDX-License-Identifier: AGPL-3.0-or-later

/// dog.sol -- Dai liquidation module 2.0
// original source: https://github.com/makerdao/dss/blob/master/src/dog.sol

pragma solidity ^0.8.24;

import {Math, WAD} from "../lib/Math.sol";
import {Auth} from "../lib/Auth.sol";
import {CircuitBreaker} from "../lib/CircuitBreaker.sol";
import {ICDPEngine} from "../interfaces/ICDPEngine.sol";

interface ICollateralAuction {
    function collateral_type() external view returns (bytes32);
    function start_auction(
        // tab
        uint256 coin_amount,
        // lot
        uint256 collateral_amount,
        // usr
        address user,
        // kpr
        address keeper
    ) external returns (uint256);
}

// Vow - DSEngine contract
interface IDSEngine {
    // fess
    function push_debt_to_queue(uint256 debt) external;
}

contract LiquidationEngine is Auth, CircuitBreaker {
    // --- Data ---
    struct Collateral {
        // clip
        address auction;
        // chop - Liquidation Penalty [wad]
        uint256 penalty;
        // hole: Max DAI needed to cover debt+fees of active auctions per collateral type [rad]
        uint256 max_coin;
        // dirt: Amount of DAI needed to cover debt+fees of active auctions per collateral type [rad]
        uint256 coin_amount;
    }

    ICDPEngine public immutable cdp_engine; // CDP Engine

    mapping(bytes32 => Collateral) public collaterals;

    // Debt Engine
    IDSEngine public ds_engine;
    // Max DAI needed to cover debt+fees of all active auctions [rad]
    uint256 public max_coin;
    // Amount of DAI needed to cover debt+fees of all active auctions [rad]
    uint256 public total_coin;

    // --- Events ---
    // event Rely(address indexed usr);
    // event Deny(address indexed usr);

    // event File(bytes32 indexed what, uint256 data);
    // event File(bytes32 indexed what, address data);
    // event File(bytes32 indexed ilk, bytes32 indexed what, uint256 data);
    // event File(bytes32 indexed ilk, bytes32 indexed what, address clip);

    event Liquidate(
        bytes32 indexed col_type,
        address indexed cdp,
        // ink
        uint256 delta_col,
        // art
        uint256 delta_debt,
        // due: amount to be raised
        uint256 due,
        // clip
        address auction,
        // id
        uint256 indexed id
    );
    event Remove(bytes32 indexed col_type, uint256 rad);

    // --- Init ---
    constructor(address cdp_engine_) {
        cdp_engine = ICDPEngine(cdp_engine_);
    }

    // --- Administration ---
    // file
    // function set(bytes32 what, address data) external auth {
    //     if (what == "vow") vow = VowLike(data);
    //     else revert("Dog/file-unrecognized-param");
    //     emit File(what, data);
    // }
    // function set(bytes32 what, uint256 data) external auth {
    //     if (what == "Hole") Hole = data;
    //     else revert("Dog/file-unrecognized-param");
    //     emit File(what, data);
    // }
    // function set(bytes32 ilk, bytes32 what, uint256 data) external auth {
    //     if (what == "chop") {
    //         require(data >= WAD, "Dog/file-chop-lt-WAD");
    //         ilks[ilk].chop = data;
    //     } else if (what == "hole") ilks[ilk].hole = data;
    //     else revert("Dog/file-unrecognized-param");
    //     emit File(ilk, what, data);
    // }
    // function set(bytes32 ilk, bytes32 what, address clip) external auth {
    //     if (what == "clip") {
    //         require(
    //             ilk == ICollateralAuction(clip).collateral_type(),
    //             "Dog/file-ilk-neq-clip.ilk"
    //         );
    //         ilks[ilk].clip = clip;
    //     } else revert("Dog/file-unrecognized-param");
    //     emit File(ilk, what, clip);
    // }

    /**
     * @dev returns the liquidation penalty for a collateral type registered in this contract
     * @param col_type Collateral type
     * @return penalty Liquidation penalty
     * @notice original source code name: chop
     */
    function penalty(bytes32 col_type) external view returns (uint256) {
        return collaterals[col_type].penalty;
    }

    // --- CDP Liquidation: all bark and no bite ---
    //
    // Liquidate a Vault and start a Dutch auction to sell its collateral for COIN.
    //
    // The third argument is the address that will receive the liquidation reward, if any.
    //
    // The entire Vault will be liquidated except when the target amount of COIN to be raised in
    // the resulting auction (debt of CDP + liquidation penalty) causes either total_coin to exceed
    // Hole or collateral.coin_amount to exceed collateral.max_coin by an economically significant amount. In that
    // case, a partial liquidation is performed to respect the global and per-collateral limits on
    // outstanding COIN target. The one exception is if the resulting auction would likely
    // have too little collateral to be interesting to Keepers (debt taken from Vault < collateral.min_coin),
    // in which case the function reverts. Please refer to the code and comments within if
    // more detail is desired.
    /**
     * @dev Liquidate a CDP and start a Dutch auction to sell its collateral for COIN.
     * @param col_type Collateral type
     * @param cdp CDP address
     * @param keeper Keeper address
     * @return id Auction ID
     */
    function liquidate(
        // ilk
        bytes32 col_type,
        // urn
        address cdp,
        // kpr
        address keeper
    ) external not_stopped returns (uint256 id) {
        // ink - collateral
        // art - debt
        ICDPEngine.Position memory pos = cdp_engine.positions(col_type, cdp);
        // rate - rate_acc
        // spot - spot_price + safety margin
        // dust - min debt that must be borrowed
        ICDPEngine.Collateral memory c = cdp_engine.collaterals(col_type);

        // Collateral data in this contract
        Collateral memory col = collaterals[col_type];
        uint256 delta_debt;
        {
            require(
                // Collateral is init,
                // first we calculate the value of the collateral for the cdp position
                // later we compare agains the amount of coin + fees that user borrowed
                c.spot > 0 &&
                    (pos.collateral * c.spot) < (pos.debt * c.rate_acc),
                "LiquidationEngine/not-unsafe"
            );

            // Get the minimum value between:
            // 1) Remaining space in the general max_coin (global limit)
            // 2) Remaining space in the collateral max_coin (per collateral limit)
            require(
                max_coin > total_coin && col.max_coin > col.coin_amount,
                "LiquidationEngine/liquidation-limit-hit"
            );
            // Max amount of debt that can be liquidated for the collateral option
            uint256 room = Math.min(
                max_coin - total_coin,
                col.max_coin - col.coin_amount
            );

            // uint256.max()/(RAD*WAD) = 115,792,089,237,316
            // calcuiate the amount to be sold for the auction
            // target coin for auction = debt * rate_acc * penalty
            // amount of debt to be raised for the auction
            delta_debt = Math.min(
                pos.debt,
                (room * WAD) / c.rate_acc / col.penalty
            );

            // Partial liquidation edge case logic
            if (pos.debt > delta_debt) {
                // after the collateral auction ends, the amount of debt that is left over, is >= min_debt that is allow for a cdp
                if (((pos.debt - delta_debt) * c.rate_acc) < c.min_debt) {
                    // If the leftover Vault would be dusty, just liquidate it entirely.
                    // This will result in at least one of dirt_i > hole_i or Dirt > Hole becoming true.
                    // The amount of excess will be bounded above by ceiling(dust_i * chop_i / WAD).
                    // This deviation is assumed to be small compared to both hole_i and Hole, so that
                    // the extra amount of target DAI over the limits intended is not of economic concern.
                    delta_debt = pos.debt;
                } else {
                    // In a partial liquidation, the resulting auction should also be non-dusty.
                    require(
                        (delta_debt * c.rate_acc) >= c.min_debt,
                        "LiquidationEngine/dusty-auction-from-partial-liquidation"
                    );
                }
            }
        }

        uint256 delta_col = (pos.collateral * delta_debt) / pos.debt;

        require(delta_col > 0, "LiquidationEngine/null-auction");
        require(
            delta_debt <= 2 ** 255 && delta_col <= 2 ** 255,
            "LiquidationEngine/overflow"
        );

        cdp_engine.liquidate_cdp({
            col_type: col_type,
            cdp: cdp,
            gem_dst: col.auction,
            debt_dst: address(ds_engine),
            delta_col: -int256(delta_col),
            delta_debt: -int256(delta_debt)
        });

        // amount of coin to be raised for the auction
        uint256 due = delta_debt * c.rate_acc;
        ds_engine.push_debt_to_queue(due);

        {
            // Avoid stack too deep
            // This calcuation will overflow if delta_debt * rate_acc exceeds ~10^14
            uint256 target_coin_amount = (due * col.penalty) / WAD;
            total_coin += target_coin_amount;
            col.coin_amount += target_coin_amount;

            id = ICollateralAuction(col.auction).start_auction({
                coin_amount: target_coin_amount,
                collateral_amount: delta_col,
                user: cdp,
                keeper: keeper
            });
        }

        emit Liquidate(
            col_type,
            cdp,
            delta_col,
            delta_debt,
            due,
            col.auction,
            id
        );
    }

    /**
     * @dev Remove coin from the auction
     * @param col_type Collateral type
     * @param rad Amount of coin to remove from the auction
     * @notice original source code name: digs
     */
    function remove_coin_from_auction(
        bytes32 col_type,
        uint256 rad
    ) external auth {
        total_coin -= rad;
        collaterals[col_type].coin_amount -= rad;
        emit Remove(col_type, rad);
    }

    function stop() external auth {
        _stop();
    }
}

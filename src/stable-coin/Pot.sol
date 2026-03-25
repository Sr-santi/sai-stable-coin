// SPDX-License-Identifier: AGPL-3.0-or-later

/// pot.sol -- Dai Savings Rate
/// Savings Account
// original source: https://github.com/sky-ecosystem/dss/blob/master/src/pot.sol

pragma solidity ^0.8.24;

import {Auth} from "../lib/Auth.sol";
import {CircuitBreaker} from "../lib/CircuitBreaker.sol";
import {Math, RAY} from "../lib/Math.sol";

/*
   "Savings Coin" is obtained when Coin is deposited into
   this contract. Each "Savings Coin" accrues Coin interest
   at the "Coin Savings Rate".

   This contract does not implement a user tradeable token
   and is intended to be used with adapters.

         --- `save` your `coin` in the `pot` ---

   - `savings_rate`: the Coin Savings Rate
   - `pie`: user balance of Savings Coin

   - `join`: start saving some coin
   - `exit`: remove some coin
   - `collect_stability_fee`: perform rate collection

*/

interface ICDPEngine {
    // move
    function transfer_coin(address src, address dst, uint256 rad) external;
    // suck
    function mint(address debt_dst, address coin_dst, uint256 rad) external;
}

contract Pot is Auth, CircuitBreaker {
    // --- Data ---
    // Normalised Savings Dai [wad]
    mapping(address => uint256) public pie;

    // Pie: Total Normalised Savings Dai  [wad]
    uint256 public total_pie;
    // dsr: The Coin Savings Rate          [ray]
    uint256 public savings_rate;
    // chi: The Rate Accumulator          [ray]
    uint256 public rate_acc;

    // vat
    ICDPEngine public cdp_engine;
    // vow: Debt / Surplus Engine
    address public ds_engine;
    // rho:  Time of last drip     [unix epoch time]
    uint256 public updated_at;

    constructor(address cdp_engine_) {
        cdp_engine = ICDPEngine(cdp_engine_);
        savings_rate = RAY;
        rate_acc = RAY;
        updated_at = block.timestamp;
    }

    // --- Administration ---

    /**
     * @dev Set the savings rate
     * @notice This should be called inmediately after drip() function is called
     * @notice if rate_acc is not updated, it means that we didn't collect the interest yet
     * @param key Key to set "savings_rate"
     * @param data Value to set
     * @notice original source code name: file
     */
    function set(bytes32 key, uint256 data) external auth not_stopped {
        require(block.timestamp == updated_at, "Pot/updated_at-not-updated");
        if (key == "savings_rate") savings_rate = data;
        else revert("Pot/set-unrecognized-param");
    }

    /**
     * @dev Set the debt/surplus engine address
     * @param key Key to set "ds_engine"
     * @param addr ds_engine address
     * @notice original source code name: file
     */
    function set(bytes32 key, address addr) external auth {
        if (key == "ds_engine") ds_engine = addr;
        else revert("Pot/set-unrecognized-param");
    }

    /**
     * @dev Stop the Pot contract and reset the savings rate to 1 RAY
     */
    function stop() external auth {
        _stop();
        savings_rate = RAY;
    }

    // --- Savings Rate Accumulation ---
    /**
     * @dev Update the rate_acc and mint the interest accumulated since the last collect_stability_fee() call
     * @return new_rate_acc The new rate_acc
     */
    function collect_stability_fee() external returns (uint256 new_rate_acc) {
        require(block.timestamp >= updated_at, "Pot/invalid-block.timestamp");
        new_rate_acc = Math.rmul(
            Math.rpow(savings_rate, block.timestamp - updated_at, RAY),
            rate_acc
        );
        uint256 delta_rate_acc = new_rate_acc - rate_acc;
        rate_acc = new_rate_acc;
        updated_at = block.timestamp;
        cdp_engine.mint(
            address(ds_engine),
            address(this),
            total_pie * delta_rate_acc
        );
    }

    // --- Savings Dai Management ---
    /**
     * @dev Called when user deposits their Coin into the Pot
     * @param wad Amount of Coin to deposit in WAD (1e18)
     */
    function join(uint256 wad) external {
        // note: wad is the normalized amount
        // note: before calling this tunction, user should call collect_stability_fee() function
        // note: without this verification, user can earn Coin that didn't claim yet
        require(block.timestamp == updated_at, "Pot/updated_at-not-updated");
        pie[msg.sender] += wad;
        total_pie += wad;
        // note: user must first transfer Coin into cdp_engine contract
        cdp_engine.transfer_coin(msg.sender, address(this), rate_acc * wad);
    }

    /**
     * @dev Called when user withdraws their Coin from the Pot
     * @param wad Amount of Coin to withdraw in WAD (1e18)
     */
    function exit(uint256 wad) external {
        // note: wad is the normalized amount
        // note: timestamp verification in not needed, because user will only lose if they don't call the collect_stability_fee() function before exiting
        pie[msg.sender] -= wad;
        total_pie -= wad;
        cdp_engine.transfer_coin(address(this), msg.sender, rate_acc * wad);
    }
}

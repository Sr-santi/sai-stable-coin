// SPDX-License-Identifier: AGPL-3.0-or-later

/// jug.sol -- Dai Lending Rate
// original source: https://github.com/sky-ecosystem/dss/blob/master/src/jug.sol

pragma solidity ^0.8.24;

import {Auth} from "../lib/Auth.sol";
import {CircuitBreaker} from "../lib/CircuitBreaker.sol";
import {ICDPEngine} from "../interfaces/ICDPEngine.sol";
import {Math, RAY} from "../lib/Math.sol";

contract Jug is Auth {
    // --- Data ---
    // original name: Ilk
    struct Collateral {
        // Collateral-specific, per-second stability fee contribution [ray]
        uint256 fee;
        // Time of last drip [unix epoch time]
        uint256 updated_at;
    }

    // ilks: collateral type => collateral
    mapping(bytes32 => Collateral) public collaterals;
    ICDPEngine public cdp_engine; // CDP Engine
    address public ds_engine; // Debt / Surplus Engine contract
    uint256 public base_fee; // Global, per-second stability fee contribution [ray]

    // --- Init ---
    constructor(address cdp_engine_) {
        cdp_engine = ICDPEngine(cdp_engine_);
    }

    // --- Administration ---
    /**
     * @dev set the initial fee for a collateral type in 1 RAY
     * @param col_type Collateral type
     * @notice original source code name: init
     */
    function init(bytes32 col_type) external auth {
        Collateral storage col = collaterals[col_type];
        require(col.fee == 0, "Jug/col_type-already-init");
        col.fee = RAY;
        col.updated_at = block.timestamp;
    }

    /**
     * @dev Set the fee for a collateral type
     * @param col_type Collateral type
     * @param key Key to set
     * @param data Value to set
     * @notice original source code name: file
     * @notice set function contains 3 variations
     */
    function set(bytes32 col_type, bytes32 key, uint256 data) external auth {
        require(block.timestamp == collaterals[col_type].updated_at, "Jug/updated_at-not-updated");
        if (key == "fee") collaterals[col_type].fee = data;
        else revert("Jug/set-unrecognized-key");
    }

    /**
     * @dev Set the base fee
     * @param key Key to set
     * @param data Value to set
     */
    function set(bytes32 key, uint256 data) external auth {
        if (key == "base_fee") base_fee = data;
        else revert("Jug/set-unrecognized-key");
    }

    /**
     * @dev Set the debt/surplus engine address
     * @param key Key to set
     * @param data Value to set
     */
    function set(bytes32 key, address data) external auth {
        if (key == "ds_engine") ds_engine = data;
        else revert("Jug/set-unrecognized-key");
    }

    // --- Stability Fee Collection ---
    /**
     * @dev Calculate the compounded interest for the stability fee and accrue interests (update rate_acc)
     * @param col_type Collateral type
     */
    function drip(bytes32 col_type) external returns (uint256 rate) {
        require(block.timestamp >= collaterals[col_type].updated_at, "Jug/invalid-timestamp");
        ICDPEngine.Collateral memory col = cdp_engine.collaterals(col_type);
        // new rate_acc
        rate = Math.rmul(
            Math.rpow(
                // x
                base_fee + collaterals[col_type].fee,
                // n
                block.timestamp - collaterals[col_type].updated_at,
                // b
                RAY
            ),
            col.rate_acc
        );
        cdp_engine.update_rate_acc(
            col_type,
            // receiver of the profits from the stability fee
            ds_engine,
            // difference between the new rate and the old rate
            Math.diff(rate, col.rate_acc)
        );
        collaterals[col_type].updated_at = block.timestamp;
    }
}

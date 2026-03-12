// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.24;
/// spot.sol -- Spotter
// original source: https://github.com/sky-ecosystem/dss/blob/master/src/spot.sol

import {Auth} from "../lib/Auth.sol";
import {CircuitBreaker} from "../lib/CircuitBreaker.sol";
import "../lib/Math.sol";

// VatLike
interface ICDPEngine {
    function set(bytes32, bytes32, uint256) external;
}

// PipLike
// note: I can implement the good practice for oracle calling here and modify the original implementation here
interface IPriceFeed {
    // WAD units (1e18)
    function peek() external returns (uint256, bool);
}

contract Spotter is Auth, CircuitBreaker {
    // --- Data ---
    struct Collateral {
        IPriceFeed pip; // Price Feed
        // mat in RAY units (1e27)
        uint256 liquidation_ratio; // Liquidation ratio [ray]
    }
    // spot = val (from the price feed) / mat

    // ilks: id => collateral
    mapping(bytes32 => Collateral) public collaterals;

    ICDPEngine public cdp_engine; // CDP Engine
    // par [RAY] - value of DAI in the reference asset (e.g 1 USD = 1 SAN)
    uint256 public par; // ref per dai [ray]

    // --- Events ---
    event UpdateSpot(
        bytes32 col_type,
        uint256 val, // [wad]
        uint256 spot // [ray]
    );

    // --- Init ---
    constructor(address cdp_engine_) {
        cdp_engine = ICDPEngine(cdp_engine_);
        par = RAY;
    }

    // --- Administration ---
    // file
    /**
     * @dev Set the price feed address for a collateral type
     * @param col_type Collateral type
     * @param key "pip" - State variable to set the price feed for the collateral type
     * @param pip_ Price feed address
     */
    function set(
        bytes32 col_type,
        bytes32 key,
        address pip_
    ) external auth not_stopped {
        if (key == "pip") collaterals[col_type].pip = IPriceFeed(pip_);
        else revert("Spotter/set-unrecognized-param");
    }

    // file
    /**
     * @dev Set the par value reference
     * @param key "par" - State variable to set the par value reference
     * @param data Par value reference
     */
    function set(bytes32 key, uint256 data) external auth {
        if (key == "par") par = data;
        else revert("Spotter/set-unrecognized-param");
    }

    // file
    /**
     * @dev Set the liquidation ratio for a collateral type
     * @param col_type Collateral type
     * @param key "liquidation_ratio" - State variable to set the liquidation ratio
     * @param data Liquidation ratio value
     */
    function set(
        bytes32 col_type,
        bytes32 key,
        uint256 data
    ) external auth not_stopped {
        if (key == "liquidation_ratio")
            collaterals[col_type].liquidation_ratio = data;
        else revert("Spotter/file-unrecognized-param");
    }

    // --- Update value ---
    // implement fallback pattern to get price feed values
    // to have a fallback
    /**
     * @dev Update the spot price for a collateral type
     * @param col_type Collateral type
     * @notice original source code name: poke
     */
    function update_spot(bytes32 col_type) external {
        (uint256 val, bool ok) = collaterals[col_type].pip.peek();
        // splot = (val * 10 ** 9 / par) / liquidation_ratio
        // since val is in WAD (1e18), we need to convert it to RAY (1e27)
        // we are dividing by liquidation_ratio to set a safety margin for the splot price
        uint256 spot = ok
            ? Math.rdiv(
                Math.rdiv(val * 10 ** 9, par),
                collaterals[col_type].liquidation_ratio
            )
            : 0;
        cdp_engine.set(col_type, "spot", spot);
        emit UpdateSpot(col_type, val, spot);
    }

    function stop() external auth {
        _stop();
    }
}

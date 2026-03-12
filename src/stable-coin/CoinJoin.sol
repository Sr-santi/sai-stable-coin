// SPDX-License-Identifier: AGPL-3.0-or-later

// original soruce: https://github.com/sky-ecosystem/dss/blob/master/src/join.sol
/// join.sol -- Basic token adapters

pragma solidity ^0.8.24;

import {Auth} from "../lib/Auth.sol";
import {CircuitBreaker} from "../lib/CircuitBreaker.sol";
import {RAY} from "../lib/Math.sol";

interface ICoin {
    function mint(address, uint256) external;
    function burn(address, uint256) external;
}

interface ICDPEngine {
    // function slip(bytes32, address, int) external;
    function transfer_coin(address src, address dst, uint256 wad) external; // update the balances in the CDP Engine contract
}

contract CoinJoin is Auth, CircuitBreaker {
    // vat
    ICDPEngine public cdp_engine; // CDP Engine
    // coin
    ICoin public coin; // Stablecoin Token

    // Events
    event Join(address indexed usr, uint256 wad);
    event Exit(address indexed usr, uint256 wad);

    constructor(address cdp_engine_, address coin_) {
        cdp_engine = ICDPEngine(cdp_engine_);
        coin = ICoin(coin_);
    }

    function stop() external auth {
        _stop();
    }

    /**
     * @dev Repay the debt of the user and burn the coin
     * @param usr User to repay the debt for
     * @param wad Amount of coin to repay
     */
    function join(address usr, uint256 wad) external {
        // vat.move
        cdp_engine.transfer_coin(address(this), usr, RAY * wad);
        coin.burn(msg.sender, wad);
        emit Join(usr, wad);
    }

    /**
     * @dev Transfer coin of msg.sender recorded in CDPEngine contract to this contract and mint the coin to the user
     * @notice in the CDPEngine, coins are tracked by units or RAY
     * @notice user should create a CDP to borrow the coin
     * @param usr User to mint the coin to
     * @param wad Amount of coin to mint,
     */
    function exit(address usr, uint256 wad) external not_stopped {
        // vat.move
        cdp_engine.transfer_coin(msg.sender, address(this), RAY * wad);
        coin.mint(usr, wad);
        emit Exit(usr, wad);
    }
}

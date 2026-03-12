// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.24;

contract CircuitBreaker {
    uint256 public live; // Active Flag

    event Stop();

    modifier not_stopped() {
        require(live == 1, "CircuitBreaker/not-live");
        _;
    }

    constructor() {
        live = 1;
    }

    function _stop() internal {
        live = 0;
        emit Stop();
    }
}

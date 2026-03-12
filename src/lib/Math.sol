// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.24;

// Defining constants for the math library
uint256 constant WAD = 10 ** 18;
uint256 constant RAY = 10 ** 27;
uint256 constant RAD = 10 ** 45;

library Math {
    function min(uint256 x, uint256 y) internal pure returns (uint256 z) {
        z = x <= y ? x : y;
    }

    function max(uint256 x, uint256 y) internal pure returns (uint256 z) {
        z = x >= y ? x : y;
    }

    function add(uint256 x, int256 y) internal pure returns (uint256 z) {
        return y >= 0 ? x + uint256(y) : x - uint256(-y);
    }

    function sub(uint256 x, int256 y) internal pure returns (uint256 z) {
        z = y >= 0 ? x - uint256(y) : x + uint256(-y);
    }

    function mul(uint256 x, int256 y) internal pure returns (int256 z) {
        // x < 2 ** 255
        require(int256(x) >= 0, "x > max int256");
        z = int256(x) * y;
    }

    // --- Math ---
    // function _mul(uint x, int y) internal pure returns (int z) {
    //     z = int(x) * y;
    //     require(int(x) >= 0);
    //     require(y == 0 || z / y == int(x));
    // }
    // function _sub(uint x, uint y) internal pure returns (uint z) {
    //     require((z = x - y) <= x);
    // }
    // function _mul(uint x, uint y) internal pure returns (uint z) {
    //     require(y == 0 || (z = x * y) / y == x);
    // }
}

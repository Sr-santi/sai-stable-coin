// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.24;

contract Auth {
    event GrantAuthorization(address indexed usr);
    event DenyAuthorization(address indexed usr);

    // --- Auth ---
    mapping(address => uint256) public authorized;

    modifier auth() {
        require(authorized[msg.sender] == 1, "Auth/not-authorized");
        _;
    }

    constructor() {
        authorized[msg.sender] = 1;
        emit GrantAuthorization(msg.sender);
    }

    function grant_auth(address usr) external auth {
        authorized[usr] = 1;
        emit GrantAuthorization(usr);
    }

    function deny_auth(address usr) external auth {
        authorized[usr] = 0;
        emit DenyAuthorization(usr);
    }
}

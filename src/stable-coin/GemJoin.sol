// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity ^0.8.24;

import {Auth} from "../lib/Auth.sol";
import {CircuitBreaker} from "../lib/CircuitBreaker.sol";

// original soruce: https://github.com/sky-ecosystem/dss/blob/master/src/join.sol
/// join.sol -- Basic token adapters

// IGem is the interface for the gem token, ERC-20 and in most cases, it will be used as a collateral
interface IGem {
    function decimals() external view returns (uint8);
    function transfer(address, uint) external returns (bool);
    function transferFrom(address, address, uint) external returns (bool);
}

// Interface for the DAI stablecoin, use after implement DaiJoin contract
// interface DSTokenLike {
//     function mint(address, uint) external;
//     function burn(address, uint) external;
// }

// CDP: Collateralized Debt Position, is the core of the system -> lock your collateral before borrow DAI
interface ICDPEngine {
    function modify_collateral_balance(bytes32, address, int) external;
    // function move(address, address, uint) external;
}

contract GemJoin is Auth, CircuitBreaker {
    ICDPEngine public cdp_engine; // CDP Engine
    bytes32 public collateral_type;
    IGem public gem;
    uint8 public decimals;

    // Events
    event Join(address indexed usr, uint256 wad);
    event Exit(address indexed usr, uint256 wad);

    constructor(address cdp_engine_, bytes32 collateral_type_, address gem_) {
        cdp_engine = ICDPEngine(cdp_engine_);
        collateral_type = collateral_type_;
        gem = IGem(gem_);
        decimals = gem.decimals();
    }

    function stop() external auth {
        _stop();
    }

    /**
     * @dev Modify (Increase) the collateral Balance using the collateral_type and transfers the tokens from sender into this contract with amount wad
     * @param usr User to colleact collateral for
     * @param wad Amount of collateral to lock,
     * @notice Sky (MakerDAO) uses different units for different amounts
     * wad = 1e18
     * ray = 1e27
     * rad = 1e45
     * @notice This contract should be authorized by the CDPEngine contract
     */
    function join(address usr, uint wad) external not_stopped {
        require(int(wad) >= 0, "GemJoin/overflow");
        // vat.slip
        cdp_engine.modify_collateral_balance(collateral_type, usr, int(wad));
        require(
            gem.transferFrom(msg.sender, address(this), wad),
            "GemJoin/failed-transfer"
        );
        emit Join(usr, wad);
    }

    /**
     * @dev Modify (Decrease) the collateral Balance using the collateral_type and transfer back the tokens to the user with amount wad
     * @param usr User to release collateral for
     * @param wad Amount of collateral to release,
     * @notice Sky (MakerDAO) uses different units for different amounts
     * wad = 1e18
     * ray = 1e27
     * rad = 1e45
     * @notice This contract should be authorized by the CDPEngine contract
     */
    function exit(address usr, uint wad) external {
        require(wad <= 2 ** 255, "GemJoin/overflow");
        // vat.slip
        cdp_engine.modify_collateral_balance(
            collateral_type,
            msg.sender,
            -int(wad)
        );
        require(gem.transfer(usr, wad), "GemJoin/failed-transfer");
        emit Exit(usr, wad);
    }
}

// Note: TBD, we will implement the DaiJoin contract later
// contract DaiJoin {
//     // --- Auth ---
//     mapping(address => uint) public authorized;
//     function rely(address usr) external auth {
//         authorized[usr] = 1;
//         emit Rely(usr);
//     }
//     function deny(address usr) external auth {
//         authorized[usr] = 0;
//         emit Deny(usr);
//     }
//     modifier auth() {
//         require(authorized[msg.sender] == 1, "DaiJoin/not-authorized");
//         _;
//     }

//     cdp_engineLike public cdp_engine; // CDP Engine
//     DSTokenLike public dai; // Stablecoin Token
//     uint public live; // Active Flag

//     // Events
//     event Rely(address indexed usr);
//     event Deny(address indexed usr);
//     event Join(address indexed usr, uint256 wad);
//     event Exit(address indexed usr, uint256 wad);
//     event Cage();

//     constructor(address cdp_engine_, address dai_) public {
//         authorized[msg.sender] = 1;
//         live = 1;
//         cdp_engine = cdp_engineLike(cdp_engine_);
//         dai = DSTokenLike(dai_);
//     }
//     function cage() external auth {
//         live = 0;
//         emit Cage();
//     }
//     uint constant ONE = 10 ** 27;
//     function mul(uint x, uint y) internal pure returns (uint z) {
//         require(y == 0 || (z = x * y) / y == x);
//     }
//     function join(address usr, uint wad) external {
//         cdp_engine.move(address(this), usr, mul(ONE, wad));
//         dai.burn(msg.sender, wad);
//         emit Join(usr, wad);
//     }
//     function exit(address usr, uint wad) external {
//         require(live == 1, "DaiJoin/not-live");
//         cdp_engine.move(msg.sender, address(this), mul(ONE, wad));
//         dai.mint(usr, wad);
//         emit Exit(usr, wad);
//     }
// }

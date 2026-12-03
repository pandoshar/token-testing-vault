// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

interface ITokensReceiver {
    function tokensReceived(address from, uint256 amount) external;
}

/// @notice ERC-20 that calls back the recipient on every transfer (like an ERC-777 hook).
///         Recipients opt in with `registerHook()` so ordinary contracts (the vault) are unaffected.
contract ReentrantToken is ERC20 {
    mapping(address => bool) public hooked;

    constructor() ERC20("Hook Token", "HOOK") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function registerHook() external {
        hooked[msg.sender] = true;
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (from != address(0) && hooked[to]) {
            ITokensReceiver(to).tokensReceived(from, value);
        }
    }
}

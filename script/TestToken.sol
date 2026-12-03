// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title TestToken — ERC-20 for local / testnet experiments only
/// @notice Anyone can mint. NEVER deploy this as a real token.
contract TestToken is ERC20 {
    constructor() ERC20("Test Vesting Token", "TVT") {}

    /// @notice Mints `amount` tokens (in wei, 18 decimals) to `to`. Open faucet, test only.
    /// @param to Recipient.
    /// @param amount Amount in the smallest unit.
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

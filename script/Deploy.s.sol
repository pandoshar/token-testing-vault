// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VestingVault} from "../src/VestingVault.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";

/// @notice Deploys the vault.
///         - If env TOKEN is set, the vault is created for that existing ERC-20.
///         - Otherwise a demo token "VEST" is deployed and 10,000,000 VEST are minted to the deployer.
///
/// Local:   forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast --private-key <anvil key>
/// Sepolia: forge script script/Deploy.s.sol --rpc-url sepolia --broadcast --verify --private-key $PRIVATE_KEY
contract Deploy is Script {
    function run() external returns (VestingVault vault, address tokenAddr) {
        tokenAddr = vm.envOr("TOKEN", address(0));

        vm.startBroadcast();
        if (tokenAddr == address(0)) {
            MockERC20 demo = new MockERC20("Vesting Demo Token", "VEST");
            demo.mint(msg.sender, 10_000_000 ether);
            tokenAddr = address(demo);
        }
        vault = new VestingVault(IERC20(tokenAddr));
        vm.stopBroadcast();

        console.log("Token:        ", tokenAddr);
        console.log("VestingVault: ", address(vault));
        console.log("Owner:        ", vault.owner());
    }
}

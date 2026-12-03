// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {VestingVault} from "../src/VestingVault.sol";
import {TestToken} from "./TestToken.sol";

/// @notice Local playground: deploys a test token + VestingVault on anvil and creates demo schedules.
/// Usage:
///   anvil                                   # terminal 1
///   forge script script/DeployLocal.s.sol --rpc-url http://127.0.0.1:8545 --broadcast   # terminal 2
contract DeployLocal is Script {
    // anvil's default account #0 — a publicly known DEV key, worthless outside a local node
    uint256 internal constant ANVIL_KEY_0 = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    uint64 internal constant MONTH = 30 days;

    function run() external returns (TestToken token, VestingVault vault) {
        uint256 deployerKey = vm.envOr("PRIVATE_KEY", ANVIL_KEY_0);
        address deployer = vm.addr(deployerKey);

        // demo beneficiaries (deterministic addresses, no keys needed: release() can be called by anyone)
        address team = address(uint160(uint256(keccak256("team"))));
        address investor = address(uint160(uint256(keccak256("investor"))));
        address advisor = address(uint160(uint256(keccak256("advisor"))));

        uint64 nowTs = uint64(block.timestamp);

        vm.startBroadcast(deployerKey);

        token = new TestToken();
        vault = new VestingVault(IERC20(address(token)));

        token.mint(deployer, 10_000_000 ether);
        token.transfer(address(vault), 3_000_000 ether);

        // 1) team: 12-month cliff, 48 months total, revocable
        vault.createSchedule(team, 1_000_000 ether, nowTs, 12 * MONTH, 48 * MONTH, true);
        // 2) investor: started 6 months ago (retroactive), 6-month cliff, 24 months, NOT revocable
        vault.createSchedule(investor, 1_500_000 ether, nowTs - 6 * MONTH, 6 * MONTH, 24 * MONTH, false);
        // 3) advisor: no cliff, 12 months linear, revocable
        vault.createSchedule(advisor, 300_000 ether, nowTs, 0, 12 * MONTH, true);

        vm.stopBroadcast();

        console.log("Deployer (owner)   ", deployer);
        console.log("TestToken (TVT)    ", address(token));
        console.log("VestingVault       ", address(vault));
        console.log("team      id=1     ", team);
        console.log("investor  id=2     ", investor);
        console.log("advisor   id=3     ", advisor);
        console.log("totalAllocated     ", vault.totalAllocated() / 1 ether, "TVT");
        console.log("unallocated in vault", (token.balanceOf(address(vault)) - vault.totalAllocated()) / 1 ether, "TVT");
    }
}

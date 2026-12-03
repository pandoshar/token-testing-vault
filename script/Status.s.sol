// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";

import {VestingVault} from "../src/VestingVault.sol";

/// @notice Read-only: prints every schedule of a deployed vault at the current chain time.
/// Usage:
///   VAULT=<address> forge script script/Status.s.sol --rpc-url http://127.0.0.1:8545
contract Status is Script {
    function run() external view {
        VestingVault vault = VestingVault(vm.envAddress("VAULT"));
        uint256 count = vault.scheduleCount();

        console.log("block.timestamp", block.timestamp);
        console.log("totalAllocated (TVT)", vault.totalAllocated() / 1 ether);

        for (uint256 id = 1; id <= count; ++id) {
            (address beneficiary, uint256 total, uint256 released,,,,,, bool revoked) = vault.schedules(id);
            console.log("---- schedule", id, revoked ? string("(revoked)") : string(""));
            console.log("  beneficiary", beneficiary);
            console.log("  total      ", total / 1 ether);
            console.log("  vested     ", vault.vestedAmount(id) / 1 ether);
            console.log("  released   ", released / 1 ether);
            console.log("  releasable ", vault.releasable(id) / 1 ether);
        }
    }
}

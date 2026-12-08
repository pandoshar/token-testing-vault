// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";

import {VestingVault} from "../../src/VestingVault.sol";
import {InvariantToken} from "./Handler.sol";
import {Handler} from "./Handler.sol";

contract VestingVaultInvariantTest is Test {
    Handler internal handler;
    VestingVault internal vault;
    InvariantToken internal token;

    function setUp() public {
        handler = new Handler();
        vault = handler.vault();
        token = handler.token();
        targetContract(address(handler));

        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = Handler.createSchedule.selector;
        selectors[1] = Handler.release.selector;
        selectors[2] = Handler.revoke.selector;
        selectors[3] = Handler.transferSchedule.selector;
        selectors[4] = Handler.warp.selector;
        selectors[5] = Handler.donate.selector;
        selectors[6] = Handler.withdrawUnallocated.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice The vault can always pay everything it has promised.
    function invariant_BalanceCoversAllocation() public view {
        assertGe(token.balanceOf(address(vault)), vault.totalAllocated());
    }

    /// @notice totalAllocated is exactly the sum of what each schedule can still pay out.
    function invariant_AllocatedEqualsOutstanding() public view {
        uint256 count = vault.scheduleCount();
        uint256 outstanding;
        for (uint256 id = 1; id <= count; ++id) {
            (, uint256 total, uint256 released,,,,,, bool revoked) = vault.schedules(id);
            // if revoked, the cap is the amount vested at revocation (vestedAmount is frozen)
            uint256 cap = revoked ? vault.vestedAmount(id) : total;
            outstanding += cap - released;
        }
        assertEq(vault.totalAllocated(), outstanding);
    }

    /// @notice released <= vested <= total for every schedule.
    function invariant_ReleasedLeVestedLeTotal() public view {
        uint256 count = vault.scheduleCount();
        for (uint256 id = 1; id <= count; ++id) {
            (, uint256 total, uint256 released,,,,,,) = vault.schedules(id);
            uint256 vested = vault.vestedAmount(id);
            assertLe(released, vested);
            assertLe(vested, total);
        }
    }

    /// @notice Every schedule is listed under its current beneficiary exactly once.
    function invariant_ScheduleListsAreConsistent() public view {
        uint256 count = vault.scheduleCount();
        for (uint256 id = 1; id <= count; ++id) {
            (address beneficiary,,,,,,,,) = vault.schedules(id);
            uint256[] memory ids = vault.schedulesOf(beneficiary);
            uint256 hits;
            for (uint256 i = 0; i < ids.length; ++i) {
                if (ids[i] == id) hits++;
            }
            assertEq(hits, 1);
        }
    }
}

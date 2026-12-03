// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {VestingVault} from "../src/VestingVault.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {ReentrantToken} from "./mocks/ReentrantToken.sol";
import {ReentrancyAttacker} from "./mocks/ReentrancyAttacker.sol";

contract VestingVaultTest is Test {
    MockERC20 internal token;
    VestingVault internal vault;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal stranger = makeAddr("stranger");

    uint64 internal constant START = 1_000_000;
    uint256 internal constant TOTAL = 1_000_000;
    uint64 internal constant CLIFF = 200;
    uint64 internal constant DURATION = 1000;

    function setUp() public {
        vm.warp(START);
        token = new MockERC20("Test", "TST");
        vault = new VestingVault(IERC20(address(token))); // this test contract is the owner
        token.mint(address(this), 100_000_000);
    }

    // ------------------------------------------------------------ helpers
    function _fund(uint256 amount) internal {
        token.transfer(address(vault), amount);
    }

    function _createDefault(bool revocable) internal returns (uint256 id) {
        _fund(TOTAL);
        id = vault.createSchedule(alice, TOTAL, START, CLIFF, DURATION, revocable);
    }

    // ============================================================ formula
    function test_Vested_ExampleTableFromSpec() public {
        uint256 id = _createDefault(true);

        vm.warp(START - 10);
        assertEq(vault.vestedAmount(id), 0, "before start");
        vm.warp(START + 199);
        assertEq(vault.vestedAmount(id), 0, "inside cliff");
        vm.warp(START + 200);
        assertEq(vault.vestedAmount(id), 200_000, "exactly at cliff");
        vm.warp(START + 500);
        assertEq(vault.vestedAmount(id), 500_000, "middle");
        vm.warp(START + 777);
        assertEq(vault.vestedAmount(id), 777_000, "linear");
        vm.warp(START + 1000);
        assertEq(vault.vestedAmount(id), TOTAL, "end");
        vm.warp(START + 5000);
        assertEq(vault.vestedAmount(id), TOTAL, "after end");
    }

    function test_Vested_RoundsDown() public {
        _fund(1000);
        uint256 id = vault.createSchedule(alice, 1000, START, 0, 3, false);
        vm.warp(START + 1);
        assertEq(vault.vestedAmount(id), 333);
        vm.warp(START + 2);
        assertEq(vault.vestedAmount(id), 666);
        vm.warp(START + 3);
        assertEq(vault.vestedAmount(id), 1000);
    }

    function test_Vested_RetroactiveStartInThePast() public {
        _fund(TOTAL);
        uint256 id = vault.createSchedule(alice, TOTAL, START - 500, CLIFF, DURATION, false);
        assertEq(vault.vestedAmount(id), 500_000);
        assertEq(vault.releasable(id), 500_000);
    }

    function test_Vested_CliffEqualsDuration_AllAtOnce() public {
        _fund(TOTAL);
        uint256 id = vault.createSchedule(alice, TOTAL, START, DURATION, DURATION, false);
        vm.warp(START + DURATION - 1);
        assertEq(vault.vestedAmount(id), 0);
        vm.warp(START + DURATION);
        assertEq(vault.vestedAmount(id), TOTAL);
    }

    function test_Views_RevertOnUnknownId() public {
        vm.expectRevert(abi.encodeWithSelector(VestingVault.UnknownSchedule.selector, 0));
        vault.vestedAmount(0);
        vm.expectRevert(abi.encodeWithSelector(VestingVault.UnknownSchedule.selector, 1));
        vault.releasable(1);
    }

    // ============================================================ createSchedule
    function test_Create_StoresScheduleAndEmits() public {
        _fund(TOTAL);
        vm.expectEmit(true, true, false, true, address(vault));
        emit VestingVault.ScheduleCreated(1, alice, TOTAL, START, CLIFF, DURATION, true);
        uint256 id = vault.createSchedule(alice, TOTAL, START, CLIFF, DURATION, true);

        assertEq(id, 1);
        assertEq(vault.scheduleCount(), 1);
        assertEq(vault.totalAllocated(), TOTAL);
        (address b, uint256 total, uint256 released,,,,, bool revocable, bool revoked) = vault.schedules(id);
        assertEq(b, alice);
        assertEq(total, TOTAL);
        assertEq(released, 0);
        assertTrue(revocable);
        assertFalse(revoked);
        assertEq(vault.schedulesOf(alice).length, 1);
    }

    function test_Create_RevertsOnInvalidParams() public {
        _fund(TOTAL);
        vm.expectRevert(VestingVault.ZeroAddress.selector);
        vault.createSchedule(address(0), TOTAL, START, CLIFF, DURATION, true);

        vm.expectRevert(VestingVault.ZeroAmount.selector);
        vault.createSchedule(alice, 0, START, CLIFF, DURATION, true);

        vm.expectRevert(VestingVault.ZeroDuration.selector);
        vault.createSchedule(alice, TOTAL, START, 0, 0, true);

        vm.expectRevert(abi.encodeWithSelector(VestingVault.CliffExceedsDuration.selector, DURATION + 1, DURATION));
        vault.createSchedule(alice, TOTAL, START, DURATION + 1, DURATION, true);
    }

    function test_Create_CannotPromiseMoreThanVaultHolds() public {
        _fund(1000);
        vault.createSchedule(alice, 600, START, 0, 100, true);

        vm.expectRevert(abi.encodeWithSelector(VestingVault.InsufficientUnallocated.selector, 400, 401));
        vault.createSchedule(bob, 401, START, 0, 100, true);

        vault.createSchedule(bob, 400, START, 0, 100, true); // exactly the rest is fine
        assertEq(vault.totalAllocated(), 1000);
    }

    function test_Create_OnlyOwner() public {
        _fund(TOTAL);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        vault.createSchedule(stranger, TOTAL, START, CLIFF, DURATION, true);
    }

    // ============================================================ release
    function test_Release_SeveralTimesSumsExactlyToTotal() public {
        _fund(1000);
        uint256 id = vault.createSchedule(alice, 1000, START, 0, 3, false); // awkward rounding on purpose

        uint64[4] memory times = [START + 1, START + 2, START + 3, START + 10];
        for (uint256 i = 0; i < 3; i++) {
            vm.warp(times[i]);
            vault.release(id);
        }
        assertEq(token.balanceOf(alice), 1000);
        assertEq(vault.totalAllocated(), 0);

        vm.warp(times[3]);
        vm.expectRevert(abi.encodeWithSelector(VestingVault.NothingToRelease.selector, id));
        vault.release(id);
    }

    function test_Release_ByAnyone_PaysBeneficiaryNotCaller() public {
        uint256 id = _createDefault(true);
        vm.warp(START + 500);

        vm.expectEmit(true, true, false, true, address(vault));
        emit VestingVault.Released(id, alice, 500_000);
        vm.prank(stranger);
        vault.release(id);

        assertEq(token.balanceOf(alice), 500_000);
        assertEq(token.balanceOf(stranger), 0);
        assertEq(vault.releasable(id), 0);
        assertEq(vault.totalAllocated(), TOTAL - 500_000);
    }

    function test_Release_RevertsInsideCliffAndForUnknownId() public {
        uint256 id = _createDefault(true);
        vm.warp(START + CLIFF - 1);
        vm.expectRevert(abi.encodeWithSelector(VestingVault.NothingToRelease.selector, id));
        vault.release(id);

        vm.expectRevert(abi.encodeWithSelector(VestingVault.UnknownSchedule.selector, 99));
        vault.release(99);
    }

    function test_Release_ReentrancyWithCallbackToken() public {
        ReentrantToken hookToken = new ReentrantToken();
        VestingVault hookVault = new VestingVault(IERC20(address(hookToken)));
        ReentrancyAttacker attacker = new ReentrancyAttacker(hookVault, hookToken);

        hookToken.mint(address(hookVault), TOTAL);
        uint256 id = hookVault.createSchedule(address(attacker), TOTAL, START, 0, DURATION, false);
        attacker.setScheduleId(id);

        vm.warp(START + 500);
        hookVault.release(id);

        assertEq(attacker.reentryAttempts(), 1, "hook fired");
        assertFalse(attacker.reentrySucceeded(), "reentry must fail");
        assertEq(hookToken.balanceOf(address(attacker)), 500_000, "only the vested part");
        assertEq(hookVault.totalAllocated(), TOTAL - 500_000);
        assertEq(hookToken.balanceOf(address(hookVault)), hookVault.totalAllocated());
    }

    // ============================================================ revoke
    function test_Revoke_BeforeCliff_ReturnsEverything() public {
        uint256 id = _createDefault(true);
        uint256 ownerBefore = token.balanceOf(address(this));

        vm.warp(START + 100);
        vm.expectEmit(true, false, false, true, address(vault));
        emit VestingVault.Revoked(id, TOTAL);
        vault.revoke(id);

        assertEq(token.balanceOf(address(this)) - ownerBefore, TOTAL);
        assertEq(vault.totalAllocated(), 0);

        vm.warp(START + 10 * DURATION);
        assertEq(vault.vestedAmount(id), 0, "frozen at zero");
        vm.expectRevert(abi.encodeWithSelector(VestingVault.NothingToRelease.selector, id));
        vault.release(id);
    }

    function test_Revoke_Middle_BeneficiaryGetsOnlyVestedPart() public {
        uint256 id = _createDefault(true);
        uint256 ownerBefore = token.balanceOf(address(this));

        vm.warp(START + 500);
        vault.revoke(id);
        assertEq(token.balanceOf(address(this)) - ownerBefore, 500_000, "unvested back to owner");

        (,,,,,, uint64 revokedAt,, bool revoked) = vault.schedules(id);
        assertTrue(revoked);
        assertEq(revokedAt, START + 500);

        vm.warp(START + 10 * 365 days); // ten years later
        assertEq(vault.vestedAmount(id), 500_000, "vesting frozen");
        vault.release(id);
        assertEq(token.balanceOf(alice), 500_000);
        assertEq(vault.totalAllocated(), 0);
        assertEq(token.balanceOf(address(vault)), 0);
    }

    function test_Revoke_AfterPartialRelease() public {
        uint256 id = _createDefault(true);
        vm.warp(START + 300);
        vault.release(id); // 300k
        vm.warp(START + 600);
        vault.revoke(id); // 400k returned
        assertEq(vault.releasable(id), 300_000);
        vault.release(id);
        assertEq(token.balanceOf(alice), 600_000);
        assertEq(vault.totalAllocated(), 0);
    }

    function test_Revoke_AfterEnd_ReturnsZero() public {
        uint256 id = _createDefault(true);
        uint256 ownerBefore = token.balanceOf(address(this));
        vm.warp(START + DURATION + 1);

        vm.expectEmit(true, false, false, true, address(vault));
        emit VestingVault.Revoked(id, 0);
        vault.revoke(id);

        assertEq(token.balanceOf(address(this)), ownerBefore);
        vault.release(id);
        assertEq(token.balanceOf(alice), TOTAL);
    }

    function test_Revoke_Guards() public {
        _fund(2 * TOTAL);
        uint256 locked = vault.createSchedule(alice, TOTAL, START, CLIFF, DURATION, false);
        uint256 open = vault.createSchedule(bob, TOTAL, START, CLIFF, DURATION, true);

        vm.expectRevert(abi.encodeWithSelector(VestingVault.NotRevocable.selector, locked));
        vault.revoke(locked);

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        vault.revoke(open);

        vault.revoke(open);
        vm.expectRevert(abi.encodeWithSelector(VestingVault.AlreadyRevoked.selector, open));
        vault.revoke(open);

        vm.expectRevert(abi.encodeWithSelector(VestingVault.UnknownSchedule.selector, 3));
        vault.revoke(3);
    }

    function test_Revoke_FreesAllocationForNewSchedules() public {
        uint256 id = _createDefault(true);
        vm.warp(START + 500);
        vault.revoke(id); // 500k leaves the vault, 500k still promised to alice
        _fund(500_000);
        vault.createSchedule(bob, 500_000, START, 0, 100, false);
        assertEq(vault.totalAllocated(), 1_000_000);
    }

    // ============================================================ housekeeping
    function test_WithdrawUnallocated_NeverTouchesPromisedTokens() public {
        _createDefault(true);
        _fund(12_345); // sent by mistake

        vm.expectEmit(true, false, false, true, address(vault));
        emit VestingVault.UnallocatedWithdrawn(bob, 12_345);
        uint256 amount = vault.withdrawUnallocated(bob);

        assertEq(amount, 12_345);
        assertEq(token.balanceOf(bob), 12_345);
        assertEq(token.balanceOf(address(vault)), TOTAL);

        vm.expectRevert(VestingVault.NothingToWithdraw.selector);
        vault.withdrawUnallocated(bob);
    }

    function test_WithdrawUnallocated_Guards() public {
        _fund(10);
        vm.expectRevert(VestingVault.ZeroAddress.selector);
        vault.withdrawUnallocated(address(0));

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        vault.withdrawUnallocated(stranger);
    }

    function test_SchedulesOf_ListsIdsPerBeneficiary() public {
        _fund(3 * TOTAL);
        vault.createSchedule(alice, TOTAL, START, 0, 100, true);
        vault.createSchedule(bob, TOTAL, START, 0, 100, true);
        vault.createSchedule(alice, TOTAL, START, 0, 100, true);

        uint256[] memory a = vault.schedulesOf(alice);
        assertEq(a.length, 2);
        assertEq(a[0], 1);
        assertEq(a[1], 3);
        assertEq(vault.schedulesOf(bob).length, 1);
        assertEq(vault.schedulesOf(stranger).length, 0);
    }

    // ============================================================ bonus: transferSchedule
    function test_Transfer_MovesScheduleAndKeepsReleased() public {
        uint256 id = _createDefault(true);
        vm.warp(START + 400);
        vault.release(id); // 400k to alice

        vm.expectEmit(true, true, true, true, address(vault));
        emit VestingVault.ScheduleTransferred(id, alice, bob);
        vm.prank(alice);
        vault.transferSchedule(id, bob);

        assertEq(vault.schedulesOf(alice).length, 0);
        assertEq(vault.schedulesOf(bob).length, 1);
        assertEq(vault.schedulesOf(bob)[0], id);

        vm.warp(START + DURATION);
        vault.release(id);
        assertEq(token.balanceOf(alice), 400_000);
        assertEq(token.balanceOf(bob), 600_000);
    }

    function test_Transfer_Guards() public {
        uint256 id = _createDefault(true);

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(VestingVault.NotBeneficiary.selector, id, stranger));
        vault.transferSchedule(id, stranger);

        // even the owner cannot move someone's schedule
        vm.expectRevert(abi.encodeWithSelector(VestingVault.NotBeneficiary.selector, id, address(this)));
        vault.transferSchedule(id, address(this));

        vm.prank(alice);
        vm.expectRevert(VestingVault.ZeroAddress.selector);
        vault.transferSchedule(id, address(0));
    }

    function test_Transfer_KeepsOtherIdsInList() public {
        _fund(3 * TOTAL);
        vault.createSchedule(alice, TOTAL, START, 0, 100, true); // 1
        vault.createSchedule(alice, TOTAL, START, 0, 100, true); // 2
        vault.createSchedule(alice, TOTAL, START, 0, 100, true); // 3

        vm.prank(alice);
        vault.transferSchedule(1, bob);

        uint256[] memory a = vault.schedulesOf(alice);
        assertEq(a.length, 2);
        assertTrue((a[0] == 2 && a[1] == 3) || (a[0] == 3 && a[1] == 2));
    }

    // ============================================================ fuzz
    /// vestedAmount never exceeds total and never decreases over time.
    function testFuzz_VestedBoundedAndMonotonic(
        uint256 amount,
        uint64 start,
        uint64 cliff,
        uint64 duration,
        uint64 t1,
        uint64 t2
    ) public {
        amount = bound(amount, 1, 1e36);
        start = uint64(bound(start, 0, type(uint64).max / 4));
        duration = uint64(bound(duration, 1, type(uint64).max / 4));
        cliff = uint64(bound(cliff, 0, duration));
        t1 = uint64(bound(t1, 0, type(uint64).max / 2));
        t2 = uint64(bound(t2, t1, type(uint64).max / 2));

        token.mint(address(vault), amount);
        uint256 id = vault.createSchedule(alice, amount, start, cliff, duration, true);

        vm.warp(t1);
        uint256 v1 = vault.vestedAmount(id);
        vm.warp(t2);
        uint256 v2 = vault.vestedAmount(id);

        assertLe(v1, amount);
        assertLe(v2, amount);
        assertLe(v1, v2, "vesting must be monotonic");
    }

    /// Releasing at random moments never pays more than `total`, and at the end pays exactly `total`.
    function testFuzz_ReleaseNeverExceedsTotal(uint256 amount, uint64 duration, uint64 cliff, uint64[5] memory steps)
        public
    {
        amount = bound(amount, 1, 1e30);
        duration = uint64(bound(duration, 1, 4 * 365 days));
        cliff = uint64(bound(cliff, 0, duration));

        token.mint(address(vault), amount);
        uint256 id = vault.createSchedule(alice, amount, START, cliff, duration, false);

        uint256 t = START;
        for (uint256 i = 0; i < steps.length; i++) {
            t += bound(steps[i], 0, duration);
            vm.warp(t);
            if (vault.releasable(id) > 0) vault.release(id);
            assertLe(token.balanceOf(alice), amount);
        }
        vm.warp(START + duration);
        if (vault.releasable(id) > 0) vault.release(id);
        assertEq(token.balanceOf(alice), amount);
        assertEq(vault.totalAllocated(), 0);
    }

    /// Revoking at a random moment splits the tokens exactly between owner and beneficiary.
    function testFuzz_RevokeSplitsExactly(uint256 amount, uint64 revokeAt, uint64 claimAt) public {
        amount = bound(amount, 1, 1e30);
        revokeAt = uint64(bound(revokeAt, START - 100, START + 2 * DURATION));
        claimAt = uint64(bound(claimAt, revokeAt, revokeAt + 100 * 365 days));

        token.mint(address(vault), amount);
        uint256 id = vault.createSchedule(alice, amount, START, CLIFF, DURATION, true);
        uint256 ownerBefore = token.balanceOf(address(this));

        vm.warp(revokeAt);
        vault.revoke(id);
        vm.warp(claimAt);
        if (vault.releasable(id) > 0) vault.release(id);

        uint256 toOwner = token.balanceOf(address(this)) - ownerBefore;
        assertEq(toOwner + token.balanceOf(alice), amount);
        assertEq(token.balanceOf(address(vault)), 0);
        assertEq(vault.totalAllocated(), 0);
    }
}

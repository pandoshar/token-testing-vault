// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VestingVault} from "../src/VestingVault.sol";
import {MockERC20} from "./mocks/MockERC20.sol";

/// @dev Random sequences of create / release / revoke / transfer / donate / withdraw / time-warp.
///      The handler deploys the vault, so it is the owner.
contract Handler is Test {
    MockERC20 public token;
    VestingVault public vault;
    address[3] internal actors;
    uint256 public totalPaidToBeneficiaries;

    constructor() {
        token = new MockERC20("Inv", "INV");
        vault = new VestingVault(IERC20(address(token)));
        actors = [makeAddr("a1"), makeAddr("a2"), makeAddr("a3")];
        vm.warp(1_000_000);
    }

    function create(uint256 actorSeed, uint256 amount, uint64 cliff, uint64 duration, bool revocable) external {
        amount = bound(amount, 1, 1e27);
        duration = uint64(bound(duration, 1, 1000 days));
        cliff = uint64(bound(cliff, 0, duration));
        token.mint(address(vault), amount);
        vault.createSchedule(actors[actorSeed % 3], amount, uint64(block.timestamp), cliff, duration, revocable);
    }

    function release(uint256 idSeed) external {
        uint256 n = vault.scheduleCount();
        if (n == 0) return;
        uint256 id = bound(idSeed, 1, n);
        uint256 amount = vault.releasable(id);
        if (amount == 0) return;
        vault.release(id);
        totalPaidToBeneficiaries += amount;
    }

    function revoke(uint256 idSeed) external {
        uint256 n = vault.scheduleCount();
        if (n == 0) return;
        uint256 id = bound(idSeed, 1, n);
        (,,,,,,, bool revocable, bool revoked) = vault.schedules(id);
        if (!revocable || revoked) return;
        vault.revoke(id);
    }

    function transfer(uint256 idSeed, uint256 toSeed) external {
        uint256 n = vault.scheduleCount();
        if (n == 0) return;
        uint256 id = bound(idSeed, 1, n);
        (address b,,,,,,,,) = vault.schedules(id);
        vm.prank(b);
        vault.transferSchedule(id, actors[toSeed % 3]);
    }

    function donate(uint256 amount) external {
        token.mint(address(vault), bound(amount, 1, 1e24));
    }

    function withdraw() external {
        try vault.withdrawUnallocated(address(this)) {} catch {}
    }

    function warp(uint256 dt) external {
        vm.warp(block.timestamp + bound(dt, 0, 60 days));
    }
}

contract VestingVaultInvariantTest is Test {
    Handler internal handler;

    function setUp() public {
        handler = new Handler();
        targetContract(address(handler));
    }

    /// The vault always holds at least what it has promised.
    function invariant_BalanceCoversAllocations() public view {
        VestingVault vault = handler.vault();
        assertGe(handler.token().balanceOf(address(vault)), vault.totalAllocated());
    }

    /// totalAllocated equals the sum of what each schedule can still pay out.
    function invariant_TotalAllocatedMatchesSchedules() public view {
        VestingVault vault = handler.vault();
        uint256 n = vault.scheduleCount();
        uint256 sum;
        for (uint256 id = 1; id <= n; id++) {
            (, uint256 total, uint256 released,,,,,, bool revoked) = vault.schedules(id);
            uint256 cap = revoked ? vault.vestedAmount(id) : total;
            assertLe(released, cap);
            sum += cap - released;
        }
        assertEq(sum, vault.totalAllocated());
    }
}

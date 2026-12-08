// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {CommonBase} from "forge-std/Base.sol";
import {StdCheats} from "forge-std/StdCheats.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {VestingVault} from "../../src/VestingVault.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Drives the vault with random but valid sequences of actions.
///         The handler deploys the vault, so it is the vault owner.
contract Handler is CommonBase, StdCheats, StdUtils {
    InvariantToken public token;
    VestingVault public vault;
    address[] internal actors;

    // ghost counters (useful in the call summary when debugging)
    uint256 public ghostCreated;
    uint256 public ghostReleased;
    uint256 public ghostRevoked;
    uint256 public ghostTransferred;

    constructor() {
        vm.warp(1_700_000_000);
        token = new InvariantToken();
        vault = new VestingVault(IERC20(address(token)));
        token.mint(address(vault), 1e27);

        actors.push(makeAddr("actor0"));
        actors.push(makeAddr("actor1"));
        actors.push(makeAddr("actor2"));
        actors.push(makeAddr("actor3"));
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function _unallocated() internal view returns (uint256) {
        uint256 bal = token.balanceOf(address(vault));
        uint256 alloc = vault.totalAllocated();
        return bal > alloc ? bal - alloc : 0;
    }

    function createSchedule(
        uint256 actorSeed,
        uint256 amount,
        uint256 startOffset,
        uint256 cliff,
        uint256 duration,
        bool revocable
    ) external {
        uint256 free = _unallocated();
        if (free == 0) return;
        amount = bound(amount, 1, free < 1e24 ? free : 1e24);
        duration = bound(duration, 1, 4 * 365 days);
        cliff = bound(cliff, 0, duration);
        uint256 start = bound(startOffset, block.timestamp - 365 days, block.timestamp + 365 days);

        vault.createSchedule(_actor(actorSeed), amount, uint64(start), uint64(cliff), uint64(duration), revocable);
        ghostCreated++;
    }

    function release(uint256 idSeed, uint256 callerSeed) external {
        uint256 count = vault.scheduleCount();
        if (count == 0) return;
        uint256 id = bound(idSeed, 1, count);
        if (vault.releasable(id) == 0) return;

        vm.prank(_actor(callerSeed)); // anyone may trigger
        vault.release(id);
        ghostReleased++;
    }

    function revoke(uint256 idSeed) external {
        uint256 count = vault.scheduleCount();
        if (count == 0) return;
        uint256 id = bound(idSeed, 1, count);
        (,,,,,,, bool revocable, bool revoked) = vault.schedules(id);
        if (!revocable || revoked) return;

        vault.revoke(id);
        ghostRevoked++;
    }

    function transferSchedule(uint256 idSeed, uint256 toSeed) external {
        uint256 count = vault.scheduleCount();
        if (count == 0) return;
        uint256 id = bound(idSeed, 1, count);
        (address current,,,,,,,,) = vault.schedules(id);

        vm.prank(current);
        vault.transferSchedule(id, _actor(toSeed));
        ghostTransferred++;
    }

    function warp(uint256 dt) external {
        vm.warp(block.timestamp + bound(dt, 0, 120 days));
    }

    function donate(uint256 amount) external {
        token.mint(address(vault), bound(amount, 1, 1e24));
    }

    function withdrawUnallocated() external {
        if (_unallocated() == 0) return;
        vault.withdrawUnallocated(address(this));
    }
}

/// @notice Minimal mintable token used only by the invariant handler.
contract InvariantToken is ERC20 {
    constructor() ERC20("Invariant Token", "INV") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

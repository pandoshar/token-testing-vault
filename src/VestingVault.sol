// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @title VestingVault — token vesting with cliff, linear unlock and revocation
/// @notice One vault holds tokens for many beneficiaries. The owner (e.g. the project team)
///         creates schedules; beneficiaries (team, investors, advisors) receive tokens over time.
contract VestingVault is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ============================================================
    //  PROVIDED PART (identical to the student starter file)
    // ============================================================
    struct Schedule {
        address beneficiary;
        uint256 total;      // total tokens promised
        uint256 released;   // tokens already paid out
        uint64 start;       // unix time when vesting starts
        uint64 cliff;       // seconds after `start` before ANY token vests
        uint64 duration;    // seconds after `start` when 100% is vested
        uint64 revokedAt;   // 0 while not revoked
        bool revocable;
        bool revoked;
    }

    IERC20 public immutable token;
    uint256 public scheduleCount;                       // ids start from 1
    uint256 public totalAllocated;                      // tokens promised to beneficiaries and not yet paid out
    mapping(uint256 => Schedule) public schedules;
    mapping(address => uint256[]) private _schedulesOf;

    event ScheduleCreated(uint256 indexed id, address indexed beneficiary, uint256 amount, uint64 start, uint64 cliff, uint64 duration, bool revocable);
    event Released(uint256 indexed id, address indexed beneficiary, uint256 amount);
    event Revoked(uint256 indexed id, uint256 returnedToOwner);
    event ScheduleTransferred(uint256 indexed id, address indexed from, address indexed to);

    constructor(IERC20 token_) Ownable(msg.sender) {
        require(address(token_) != address(0), "zero token");
        token = token_;
    }

    // ============================================================
    //  IMPLEMENTATION
    // ============================================================

    /// @notice Emitted when the owner rescues tokens that are not promised to anyone.
    /// @param to Recipient of the rescued tokens.
    /// @param amount Amount withdrawn.
    event UnallocatedWithdrawn(address indexed to, uint256 amount);

    /// @notice A zero address was passed where a real address is required.
    error ZeroAddress();
    /// @notice A schedule must promise at least one token.
    error ZeroAmount();
    /// @notice A schedule must have a non-zero duration.
    error ZeroDuration();
    /// @notice The cliff cannot be longer than the whole vesting duration.
    error CliffExceedsDuration(uint64 cliff, uint64 duration);
    /// @notice The vault does not hold enough unpromised tokens for a new schedule.
    error InsufficientUnallocated(uint256 available, uint256 requested);
    /// @notice No schedule with this id exists.
    error UnknownSchedule(uint256 id);
    /// @notice Nothing is releasable for this schedule right now.
    error NothingToRelease(uint256 id);
    /// @notice The schedule was created as non-revocable.
    error NotRevocable(uint256 id);
    /// @notice The schedule has already been revoked.
    error AlreadyRevoked(uint256 id);
    /// @notice There are no unpromised tokens to withdraw.
    error NothingToWithdraw();
    /// @notice Only the current beneficiary may transfer a schedule.
    error NotBeneficiary(uint256 id, address caller);

    /// @dev Reverts with `UnknownSchedule` unless `id` is in `[1, scheduleCount]`.
    modifier scheduleExists(uint256 id) {
        if (id == 0 || id > scheduleCount) revert UnknownSchedule(id);
        _;
    }

    // ------------------------------------------------------------
    // STEP 1 — create a schedule (owner only)
    // ------------------------------------------------------------

    /// @notice Creates a new vesting schedule backed by tokens already held by the vault.
    /// @dev The vault must hold at least `amount` tokens that are not promised to other schedules.
    ///      `start` may be in the past (retroactive vesting).
    /// @param beneficiary Address that will receive the vested tokens.
    /// @param amount Total number of tokens promised by this schedule.
    /// @param start Unix timestamp (seconds) when vesting starts.
    /// @param cliff Seconds after `start` before anything vests. Must be `<= duration`.
    /// @param duration Seconds after `start` until 100% is vested. Must be `> 0`.
    /// @param revocable Whether the owner may later revoke the unvested part.
    /// @return id The id of the new schedule (ids start from 1).
    function createSchedule(
        address beneficiary,
        uint256 amount,
        uint64 start,
        uint64 cliff,
        uint64 duration,
        bool revocable
    ) external onlyOwner returns (uint256 id) {
        if (beneficiary == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (duration == 0) revert ZeroDuration();
        if (cliff > duration) revert CliffExceedsDuration(cliff, duration);

        uint256 available = _unallocated();
        if (available < amount) revert InsufficientUnallocated(available, amount);

        id = ++scheduleCount;
        schedules[id] = Schedule({
            beneficiary: beneficiary,
            total: amount,
            released: 0,
            start: start,
            cliff: cliff,
            duration: duration,
            revokedAt: 0,
            revocable: revocable,
            revoked: false
        });
        _schedulesOf[beneficiary].push(id);
        totalAllocated += amount;

        emit ScheduleCreated(id, beneficiary, amount, start, cliff, duration, revocable);
    }

    // ------------------------------------------------------------
    // STEP 2 — the vesting formula
    // ------------------------------------------------------------

    /// @notice Amount of tokens vested so far for schedule `id` (frozen at `revokedAt` if revoked).
    /// @param id Schedule id.
    /// @return The vested amount, between 0 and the schedule total.
    function vestedAmount(uint256 id) public view scheduleExists(id) returns (uint256) {
        return _vested(schedules[id]);
    }

    /// @notice Amount of tokens that can be released to the beneficiary right now.
    /// @param id Schedule id.
    /// @return `vestedAmount(id) - released`.
    function releasable(uint256 id) public view returns (uint256) {
        return vestedAmount(id) - schedules[id].released;
    }

    /// @dev Vesting formula. Time is measured from `start`; the cliff only hides the
    ///      accrued amount until `start + cliff`, it does not shift the linear curve.
    ///      All arithmetic is done in uint256, so `start + duration` cannot overflow,
    ///      and `mulDiv` multiplies before dividing with a 512-bit intermediate (no overflow, rounds down).
    function _vested(Schedule storage s) internal view returns (uint256) {
        uint256 t = s.revoked ? s.revokedAt : block.timestamp;
        uint256 start = s.start;

        // vesting is time-based by design; a few seconds of validator drift is irrelevant
        // forge-lint: disable-next-line(block-timestamp)
        if (t < start + s.cliff) return 0;
        // forge-lint: disable-next-line(block-timestamp)
        if (t >= start + s.duration) return s.total;
        return Math.mulDiv(s.total, t - start, s.duration);
    }

    // ------------------------------------------------------------
    // STEP 3 — release (anyone may call it, tokens always go to the beneficiary)
    // ------------------------------------------------------------

    /// @notice Sends all currently releasable tokens of schedule `id` to its beneficiary.
    /// @dev Anyone may call this (e.g. a keeper bot); funds always go to the beneficiary.
    ///      Follows Checks-Effects-Interactions and is additionally `nonReentrant`.
    /// @param id Schedule id.
    function release(uint256 id) external nonReentrant scheduleExists(id) {
        Schedule storage s = schedules[id];

        // Checks
        uint256 amount = _vested(s) - s.released;
        if (amount == 0) revert NothingToRelease(id);

        // Effects
        s.released += amount;
        totalAllocated -= amount;
        address beneficiary = s.beneficiary;
        emit Released(id, beneficiary, amount);

        // Interactions
        token.safeTransfer(beneficiary, amount);
    }

    // ------------------------------------------------------------
    // STEP 4 — revoke (owner only)
    // ------------------------------------------------------------

    /// @notice Revokes schedule `id`: the unvested part is returned to the owner and vesting is frozen.
    /// @dev The part vested at the moment of revocation stays claimable via `release`.
    ///      Revoking a fully vested schedule is allowed and returns 0.
    /// @param id Schedule id. Must be revocable and not yet revoked.
    function revoke(uint256 id) external nonReentrant onlyOwner scheduleExists(id) {
        Schedule storage s = schedules[id];
        if (!s.revocable) revert NotRevocable(id);
        if (s.revoked) revert AlreadyRevoked(id);

        uint256 unvested = s.total - _vested(s); // computed with block.timestamp, before freezing

        s.revoked = true;
        // uint64 holds timestamps until year 584942417355, so the cast cannot truncate
        // forge-lint: disable-next-line(unsafe-typecast)
        s.revokedAt = uint64(block.timestamp); // from now on _vested() is frozen at this moment
        totalAllocated -= unvested;
        emit Revoked(id, unvested);

        if (unvested > 0) token.safeTransfer(owner(), unvested);
    }

    // ------------------------------------------------------------
    // STEP 5 — housekeeping
    // ------------------------------------------------------------

    /// @notice Sends every token not promised to a beneficiary (`balance - totalAllocated`) to `to`.
    /// @dev Used to rescue tokens sent to the vault by mistake. Never touches promised tokens.
    /// @param to Recipient of the rescued tokens.
    /// @return amount Amount withdrawn.
    function withdrawUnallocated(address to) external nonReentrant onlyOwner returns (uint256 amount) {
        if (to == address(0)) revert ZeroAddress();
        amount = _unallocated();
        if (amount == 0) revert NothingToWithdraw();

        emit UnallocatedWithdrawn(to, amount);
        token.safeTransfer(to, amount);
    }

    /// @notice Ids of all schedules currently owned by `beneficiary`.
    /// @param beneficiary Address to query.
    /// @return Array of schedule ids (order is not guaranteed after transfers).
    function schedulesOf(address beneficiary) external view returns (uint256[] memory) {
        return _schedulesOf[beneficiary];
    }

    // ------------------------------------------------------------
    // BONUS — a beneficiary can hand the schedule to another address
    // ------------------------------------------------------------

    /// @notice Moves schedule `id` to a new beneficiary (e.g. a new wallet). Already released amount is kept.
    /// @dev Only the current beneficiary may call. Updates `schedulesOf` for both addresses.
    /// @param id Schedule id.
    /// @param newBeneficiary Address that will own the schedule from now on.
    function transferSchedule(uint256 id, address newBeneficiary) external scheduleExists(id) {
        Schedule storage s = schedules[id];
        address from = s.beneficiary;
        if (msg.sender != from) revert NotBeneficiary(id, msg.sender);
        if (newBeneficiary == address(0)) revert ZeroAddress();

        _removeScheduleId(from, id);
        _schedulesOf[newBeneficiary].push(id);
        s.beneficiary = newBeneficiary;

        emit ScheduleTransferred(id, from, newBeneficiary);
    }

    // ------------------------------------------------------------
    // Internal helpers
    // ------------------------------------------------------------

    /// @dev Tokens in the vault that are not promised to anyone. Returns 0 instead of
    ///      underflowing if the balance somehow dropped below `totalAllocated`
    ///      (e.g. a rebasing / fee-charging token).
    function _unallocated() internal view returns (uint256) {
        uint256 balance = token.balanceOf(address(this));
        return balance > totalAllocated ? balance - totalAllocated : 0;
    }

    /// @dev Swap-and-pop removal of `id` from `_schedulesOf[holder]`. O(n) in the holder's schedule count.
    function _removeScheduleId(address holder, uint256 id) internal {
        uint256[] storage ids = _schedulesOf[holder];
        uint256 len = ids.length;
        for (uint256 i = 0; i < len; ++i) {
            if (ids[i] == id) {
                ids[i] = ids[len - 1];
                ids.pop();
                return;
            }
        }
    }
}

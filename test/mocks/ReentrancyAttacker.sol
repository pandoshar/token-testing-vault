// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {VestingVault} from "../../src/VestingVault.sol";
import {ReentrantToken, ITokensReceiver} from "./ReentrantToken.sol";

/// @notice Beneficiary contract that tries to call `release` again while receiving tokens.
contract ReentrancyAttacker is ITokensReceiver {
    VestingVault public immutable vault;
    uint256 public scheduleId;
    uint256 public reentryAttempts;
    bool public reentrySucceeded;

    constructor(VestingVault vault_, ReentrantToken token_) {
        vault = vault_;
        token_.registerHook();
    }

    function setScheduleId(uint256 id) external {
        scheduleId = id;
    }

    function tokensReceived(address, uint256) external override {
        if (reentryAttempts > 0) return; // try once per transfer chain
        reentryAttempts++;
        try vault.release(scheduleId) {
            reentrySucceeded = true;
        } catch {}
    }
}

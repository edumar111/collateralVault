// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {ChainlinkOracle} from "../../src/oracles/ChainlinkOracle.sol";
import {MockAggregator} from "../mocks/MockAggregator.sol";

/// @notice Formal verification with Halmos (symbolic execution). Each `check_` function is
/// proven for ALL values of its parameters, not sampled. Run:
///   halmos --contract SymbolicOracleTest
contract SymbolicOracleTest is Test {
    uint256 internal constant MAX_AGE = 1755 + 5 minutes;
    uint256 internal constant GRACE = 1 hours;

    MockAggregator internal feed;
    MockAggregator internal sequencer;
    ChainlinkOracle internal oracle;

    function setUp() public {
        feed = new MockAggregator(8);
        sequencer = new MockAggregator(0);
        oracle = new ChainlinkOracle(address(feed), address(sequencer), MAX_AGE, GRACE);
    }

    /// @dev Sets up symbolic rounds and returns whether they form a valid input.
    function _setRounds(int256 answer, uint256 updatedAt, int256 seqAnswer, uint256 seqStartedAt, uint256 nowTs)
        internal
        returns (bool valid)
    {
        feed.setRound(answer, updatedAt, updatedAt);
        sequencer.setRound(seqAnswer, seqStartedAt, seqStartedAt);
        vm.warp(nowTs);

        bool sequencerOk = seqAnswer == 0 && seqStartedAt != 0 && seqStartedAt <= nowTs && nowTs - seqStartedAt > GRACE;
        bool answerOk = answer > 0 && uint256(answer) <= type(uint256).max / 1e10; // scaling cannot overflow
        bool fresh = updatedAt != 0 && updatedAt <= nowTs && nowTs - updatedAt <= MAX_AGE;
        valid = sequencerOk && answerOk && fresh;
    }

    /// @notice Soundness: if getLatestPrice() returns, the input was valid (sequencer up past
    /// its grace period, positive answer, fresh round).
    function check_Oracle_SuccessImpliesValid(
        int256 answer,
        uint256 updatedAt,
        int256 seqAnswer,
        uint256 seqStartedAt,
        uint256 nowTs
    ) public {
        bool valid = _setRounds(answer, updatedAt, seqAnswer, seqStartedAt, nowTs);
        try oracle.getLatestPrice() {
            assert(valid);
        } catch {}
    }

    /// @notice Completeness: every valid input is accepted (the oracle never rejects a good price).
    function check_Oracle_ValidImpliesSuccess(
        int256 answer,
        uint256 updatedAt,
        int256 seqAnswer,
        uint256 seqStartedAt,
        uint256 nowTs
    ) public {
        bool valid = _setRounds(answer, updatedAt, seqAnswer, seqStartedAt, nowTs);
        vm.assume(valid);
        try oracle.getLatestPrice() {}
        catch {
            assert(false);
        }
    }

    /// @notice Correctness: an accepted price is exactly the answer scaled from 8 to 18 decimals,
    /// with the round's own timestamp.
    function check_Oracle_PriceIsScaledAnswer(int256 answer, uint256 updatedAt, uint256 nowTs) public {
        _setRounds(answer, updatedAt, 0, 1, nowTs);
        try oracle.getLatestPrice() returns (uint256 price, uint256 timestamp) {
            assert(price == uint256(answer) * 1e10);
            assert(timestamp == updatedAt);
        } catch {}
    }

    /// @notice A price older than the max age is always rejected, whatever the other inputs.
    function check_StalePriceAlwaysRejected(int256 answer, uint256 updatedAt, uint256 nowTs) public {
        vm.assume(updatedAt <= nowTs && nowTs - updatedAt > MAX_AGE);
        feed.setRound(answer, updatedAt, updatedAt);
        sequencer.setRound(0, 1, 1);
        vm.warp(nowTs);
        try oracle.getLatestPrice() {
            assert(false);
        } catch {}
    }
}

// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IPriceOracle} from "../IPriceOracle.sol";
import {AggregatorV3Interface} from "../interfaces/AggregatorV3Interface.sol";

/// @title ChainlinkOracle
/// @notice IPriceOracle adapter for a Chainlink ETH/USD feed on an L2 such as Arbitrum.
/// It rejects invalid or stale prices, rejects prices while the L2 sequencer is down
/// or just restarted, and converts the feed's decimals (8) to 18.
/// @dev When the sequencer is down, L1 users can still force transactions through the
/// delayed inbox while prices are frozen. Blocking for a grace period after it comes back
/// gives users time to fix their positions before liquidations resume.
contract ChainlinkOracle is IPriceOracle {
    AggregatorV3Interface public immutable priceFeed;
    /// @notice Chainlink L2 Sequencer Uptime Feed, or address(0) on networks without one.
    AggregatorV3Interface public immutable sequencerUptimeFeed;
    /// @notice Max age of a price, in seconds. Set from the feed's heartbeat in Chainlink's docs.
    uint256 public immutable maxPriceAge;
    /// @notice Seconds to wait after the sequencer comes back up before trusting prices.
    uint256 public immutable gracePeriod;

    /// @dev Multiplier from the feed's decimals to 18 decimals.
    uint256 private immutable scale;

    error InvalidAddress();
    error InvalidConfig();
    error InvalidPrice();
    error StalePrice();
    error SequencerDown();
    error SequencerStatusUnknown();
    error GracePeriodNotOver();

    /// @param priceFeedAddress Chainlink ETH/USD aggregator
    /// @param sequencerFeedAddress Chainlink L2 sequencer uptime feed, or address(0) to skip the check
    /// @param maxPriceAge_ Feed heartbeat (plus a small buffer), in seconds
    /// @param gracePeriod_ Delay after a sequencer restart, in seconds (Chainlink suggests 3600)
    constructor(address priceFeedAddress, address sequencerFeedAddress, uint256 maxPriceAge_, uint256 gracePeriod_) {
        if (priceFeedAddress == address(0)) revert InvalidAddress();
        if (maxPriceAge_ == 0) revert InvalidConfig();

        priceFeed = AggregatorV3Interface(priceFeedAddress);
        sequencerUptimeFeed = AggregatorV3Interface(sequencerFeedAddress);
        maxPriceAge = maxPriceAge_;
        gracePeriod = gracePeriod_;

        uint8 feedDecimals = priceFeed.decimals();
        if (feedDecimals > 18) revert InvalidConfig();
        scale = 10 ** (18 - feedDecimals);
    }

    /// @inheritdoc IPriceOracle
    /// @dev Reverts instead of returning a price that should not be used.
    function getLatestPrice() external view returns (uint256 price, uint256 timestamp) {
        _checkSequencer();

        // roundId/startedAt/answeredInRound are not needed (answeredInRound is deprecated).
        // slither-disable-start unused-return
        // forge-lint: disable-next-line(unused-return)
        (, int256 answer,, uint256 updatedAt,) = priceFeed.latestRoundData();
        // slither-disable-end unused-return
        if (answer <= 0) revert InvalidPrice();
        // Prices are refreshed on a heartbeat of hours; seconds of timestamp drift do not matter.
        // forge-lint: disable-next-line(block-timestamp)
        if (updatedAt == 0 || updatedAt > block.timestamp || block.timestamp - updatedAt > maxPriceAge) {
            revert StalePrice();
        }

        // forge-lint: disable-next-line(unsafe-typecast)
        return (uint256(answer) * scale, updatedAt); // answer > 0 checked above
    }

    /// @dev Sequencer feed: answer 0 = up, 1 = down; startedAt = when the status last changed.
    function _checkSequencer() private view {
        if (address(sequencerUptimeFeed) == address(0)) return;

        // slither-disable-start unused-return
        // forge-lint: disable-next-line(unused-return)
        (, int256 answer, uint256 startedAt,,) = sequencerUptimeFeed.latestRoundData();
        // slither-disable-end unused-return
        if (answer != 0) revert SequencerDown();
        // startedAt is 0 when the feed has not been initialized yet.
        if (startedAt == 0) revert SequencerStatusUnknown();
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp - startedAt <= gracePeriod) revert GracePeriodNotOver();
    }
}

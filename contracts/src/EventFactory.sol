// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {EventTicket} from "./EventTicket.sol";
import {IEventFactory} from "./interfaces/IEventFactory.sol";
import {EventParams} from "./interfaces/IEventTicket.sol";

/// Creates one EventTicket contract per event (Factory pattern) and keeps the
/// registry of all events, so that TicketMarketplace accepts only tickets of
/// the platform.
contract EventFactory is IEventFactory {
    /// Maximum markup an organizer may allow on resale: 50%.
    uint16 public constant MAX_MARKUP_BPS = 5_000;

    address public immutable marketplace;

    address[] private events;
    mapping(address => bool) public isEvent;
    mapping(address => address[]) private eventsByOrganizer;

    error ZeroAddress();
    error InvalidPrice();
    error InvalidSupply();
    error DateInThePast(uint256 date, uint256 nowTimestamp);
    error MarkupTooHigh(uint16 markupBps, uint16 maxMarkupBps);

    event EventCreated(
        address indexed eventTicket, address indexed organizer, string name, uint256 ticketPrice, uint256 date
    );

    constructor(address marketplace_) {
        if (marketplace_ == address(0)) revert ZeroAddress();
        marketplace = marketplace_;
    }

    /// Deploys a new EventTicket; the caller becomes its organizer.
    function createEvent(EventParams calldata params) external returns (address eventTicket) {
        if (params.ticketPrice == 0) revert InvalidPrice();
        if (params.maxSupply == 0) revert InvalidSupply();
        if (params.date <= block.timestamp) revert DateInThePast(params.date, block.timestamp);
        if (params.maxMarkupBps > MAX_MARKUP_BPS) revert MarkupTooHigh(params.maxMarkupBps, MAX_MARKUP_BPS);

        // EventTicket is our own contract and its constructor makes no external calls.
        eventTicket = address(new EventTicket(params, msg.sender, marketplace));

        events.push(eventTicket);
        isEvent[eventTicket] = true;
        eventsByOrganizer[msg.sender].push(eventTicket);

        // forge-lint: disable-next-line(reentrancy-events)
        emit EventCreated(eventTicket, msg.sender, params.name, params.ticketPrice, params.date);
    }

    function getEvents() external view returns (address[] memory) {
        return events;
    }

    function getEventsByOrganizer(address organizer) external view returns (address[] memory) {
        return eventsByOrganizer[organizer];
    }

    function eventCount() external view returns (uint256) {
        return events.length;
    }
}

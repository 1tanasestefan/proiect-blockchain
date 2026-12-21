// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {IEventTicket, EventParams} from "./interfaces/IEventTicket.sol";
import {PricingLib} from "./libraries/PricingLib.sol";

/// The tickets of one event, as ERC-721 tokens. One contract is deployed per
/// event by EventFactory (Factory pattern).
///
/// - Tickets are bought at face value with `buyTicket`.
/// - Tickets can change owner only through TicketMarketplace, at a capped price
///   (anti-scalping); direct transfers between users are rejected.
/// - If the event is cancelled, each holder claims a refund of the face value,
///   credited to `pendingWithdrawals` and withdrawn with `withdraw`
///   (Withdrawal pattern).
/// - At the entrance, the holder signs a message with their wallet and the
///   organizer verifies the signature on-chain with `checkIn`.
contract EventTicket is ERC721, IEventTicket {
    using PricingLib for uint256;

    /// Packed in a single storage slot: 128 + 40 + 32 + 32 + 16 + 8 = 256 bits.
    struct EventInfo {
        uint128 ticketPrice;
        uint40 date;
        uint32 maxSupply;
        uint32 sold;
        uint16 maxMarkupBps;
        bool cancelled;
    }

    address public immutable organizer;
    address public immutable marketplace;

    EventInfo public info;
    string private baseTokenURI;

    /// Ticket sales the organizer can withdraw after the event has started.
    uint256 public organizerProceeds;

    /// Refunds waiting to be withdrawn (Withdrawal pattern).
    mapping(address => uint256) public pendingWithdrawals;

    mapping(uint256 => bool) public checkedIn;

    error NotOrganizer(address caller);
    error EventIsCancelled();
    error EventNotCancelled();
    error EventAlreadyStarted();
    error EventNotStarted();
    error SoldOut();
    error WrongPayment(uint256 expected, uint256 sent);
    error NotTicketOwner(uint256 tokenId, address caller);
    error TransferNotAllowed();
    error AlreadyCheckedIn(uint256 tokenId);
    error InvalidSignature();
    error NothingToWithdraw();
    error TransferFailed();

    event TicketBought(address indexed buyer, uint256 indexed tokenId, uint256 price);
    event EventCancelled(uint256 ticketsSold);
    event RefundClaimed(address indexed holder, uint256 indexed tokenId, uint256 amount);
    event Withdrawal(address indexed account, uint256 amount);
    event TicketCheckedIn(uint256 indexed tokenId, address indexed holder);

    modifier onlyOrganizer() {
        if (msg.sender != organizer) revert NotOrganizer(msg.sender);
        _;
    }

    modifier notCancelled() {
        if (info.cancelled) revert EventIsCancelled();
        _;
    }

    modifier beforeEvent() {
        if (block.timestamp >= info.date) revert EventAlreadyStarted();
        _;
    }

    /// Called only by EventFactory: organizer_ is msg.sender of createEvent and
    /// marketplace_ is checked against zero by the factory's constructor.
    // forge-lint: disable-next-line(missing-zero-check)
    constructor(EventParams memory params, address organizer_, address marketplace_)
        ERC721(params.name, params.symbol)
    {
        organizer = organizer_;
        marketplace = marketplace_;
        info = EventInfo({
            ticketPrice: params.ticketPrice,
            date: params.date,
            maxSupply: params.maxSupply,
            sold: 0,
            maxMarkupBps: params.maxMarkupBps,
            cancelled: false
        });
        baseTokenURI = params.baseTokenURI;
    }

    // -----------------------------------------------------------------------
    // Buying
    // -----------------------------------------------------------------------

    /// Buys one ticket at face value. Token ids start at 1.
    function buyTicket() external payable notCancelled beforeEvent returns (uint256 tokenId) {
        EventInfo memory e = info; // a single SLOAD for the whole struct
        if (e.sold >= e.maxSupply) revert SoldOut();
        if (msg.value != e.ticketPrice) revert WrongPayment(e.ticketPrice, msg.value);

        tokenId = uint256(e.sold) + 1;
        info.sold = e.sold + 1;
        organizerProceeds += msg.value;

        emit TicketBought(msg.sender, tokenId, msg.value);
        _safeMint(msg.sender, tokenId); // calls onERC721Received if the buyer is a contract
    }

    // -----------------------------------------------------------------------
    // Cancellation and refunds (Withdrawal pattern)
    // -----------------------------------------------------------------------

    /// Cancels the event. The ticket sales are kept in the contract for refunds.
    function cancelEvent() external onlyOrganizer notCancelled beforeEvent {
        info.cancelled = true;
        organizerProceeds = 0;
        emit EventCancelled(info.sold);
    }

    /// Burns a ticket of a cancelled event and credits its face value to the holder.
    function claimRefund(uint256 tokenId) external {
        if (!info.cancelled) revert EventNotCancelled();
        if (ownerOf(tokenId) != msg.sender) revert NotTicketOwner(tokenId, msg.sender);

        uint256 amount = info.ticketPrice;
        pendingWithdrawals[msg.sender] += amount;
        emit RefundClaimed(msg.sender, tokenId, amount);
        _burn(tokenId);
    }

    /// Withdraws the refunds credited to the caller.
    function withdraw() external {
        uint256 amount = pendingWithdrawals[msg.sender];
        if (amount == 0) revert NothingToWithdraw();

        pendingWithdrawals[msg.sender] = 0; // effects before the interaction
        emit Withdrawal(msg.sender, amount);
        _sendEther(msg.sender, amount);
    }

    /// The organizer withdraws the ticket sales once the event has started.
    function withdrawProceeds() external onlyOrganizer notCancelled {
        if (block.timestamp < info.date) revert EventNotStarted();
        uint256 amount = organizerProceeds;
        if (amount == 0) revert NothingToWithdraw();

        organizerProceeds = 0;
        emit Withdrawal(organizer, amount);
        _sendEther(organizer, amount);
    }

    // -----------------------------------------------------------------------
    // Check-in with the holder's signature
    // -----------------------------------------------------------------------

    /// The message the holder signs at the entrance (with `personal_sign`).
    /// It binds the signature to this contract, this chain and this ticket.
    function checkInHash(uint256 tokenId) public view returns (bytes32) {
        return keccak256(abi.encodePacked(address(this), block.chainid, tokenId));
    }

    /// Verifies that `signature` was produced by the current holder of
    /// `tokenId` and marks the ticket as used.
    function checkIn(uint256 tokenId, bytes calldata signature) external onlyOrganizer notCancelled {
        if (checkedIn[tokenId]) revert AlreadyCheckedIn(tokenId);
        address holder = _requireOwned(tokenId);

        bytes32 digest = MessageHashUtils.toEthSignedMessageHash(checkInHash(tokenId));
        if (ECDSA.recover(digest, signature) != holder) revert InvalidSignature();

        checkedIn[tokenId] = true;
        emit TicketCheckedIn(tokenId, holder);
    }

    // -----------------------------------------------------------------------
    // Views used by the frontend and by TicketMarketplace
    // -----------------------------------------------------------------------

    function isCancelled() external view returns (bool) {
        return info.cancelled;
    }

    function hasStarted() external view returns (bool) {
        return block.timestamp >= info.date;
    }

    function ticketsLeft() external view returns (uint256) {
        return info.maxSupply - info.sold;
    }

    function maxResalePrice() external view returns (uint256) {
        return uint256(info.ticketPrice).maxResalePrice(info.maxMarkupBps);
    }

    // -----------------------------------------------------------------------
    // Internals
    // -----------------------------------------------------------------------

    function _baseURI() internal view override returns (string memory) {
        return baseTokenURI;
    }

    /// Hook of every mint, transfer and burn. Transfers between users are
    /// allowed only when TicketMarketplace performs them, and never for a
    /// ticket that has already been used.
    function _update(address to, uint256 tokenId, address auth) internal override returns (address) {
        address from = _ownerOf(tokenId);
        bool isTransfer = from != address(0) && to != address(0);
        if (isTransfer && (msg.sender != marketplace || checkedIn[tokenId])) {
            revert TransferNotAllowed();
        }
        return super._update(to, tokenId, auth);
    }

    function _sendEther(address to, uint256 amount) private {
        // Only called with msg.sender or the organizer, after zeroing their balance.
        // forge-lint: disable-next-line(arbitrary-send-eth)
        (bool success,) = payable(to).call{value: amount}("");
        if (!success) revert TransferFailed();
    }
}

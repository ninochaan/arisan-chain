// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ArisanChain — rotating savings circles (arisan) in tUSD8 on Aevum
/// @notice The pot is held by this contract, never by the organizer.
///         That is the whole point: in a traditional arisan the organizer
///         collects everyone's money and can abscond with it. Here nobody
///         can — contributions go straight into the contract and the pot
///         releases automatically to the round's recipient.
/// @dev No admin key, no upgrade path, no pause. One immutable token.
interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

contract ArisanChain {
    IERC20 public immutable token;

    struct Circle {
        address creator;
        address[] members;
        uint256 contribution; // fixed tUSD8 amount per member per round
        uint256 roundDuration; // seconds per round
        uint256 roundDeadline;
        uint256 currentRound; // 0-indexed; payout order = members order
        uint256 paidThisRound;
        bool cancelled;
        bool completed;
        mapping(address => bool) isMember;
        mapping(uint256 => mapping(address => bool)) paid; // round => member => paid
        mapping(address => uint256) missedRounds;
    }

    Circle[] private _circles;
    uint256 private _lock = 1;

    event CircleCreated(uint256 indexed id, address indexed creator, uint256 members, uint256 contribution, uint256 roundDuration);
    event Contributed(uint256 indexed id, uint256 indexed round, address indexed member, uint256 amount);
    event PotReleased(uint256 indexed id, uint256 indexed round, address indexed recipient, uint256 amount, uint256 paidCount);
    event RoundMissed(uint256 indexed id, uint256 indexed round, address indexed member);
    event CircleCancelled(uint256 indexed id, uint256 refundedMembers);
    event CircleCompleted(uint256 indexed id);

    modifier nonReentrant() {
        require(_lock == 1, "reentrant");
        _lock = 2;
        _;
        _lock = 1;
    }

    constructor(address token_) {
        require(token_ != address(0), "token=0");
        token = IERC20(token_);
    }

    function circleCount() external view returns (uint256) {
        return _circles.length;
    }

    /// @notice Create a circle. Payout order is the members array order:
    ///         round r pays members[r]. Every member pays `contribution`
    ///         each round, so over N rounds everyone pays N x contribution
    ///         and receives one pot of up to N x contribution.
    function createCircle(address[] calldata members, uint256 contribution, uint256 roundDuration)
        external
        returns (uint256 id)
    {
        uint256 n = members.length;
        require(n >= 2 && n <= 50, "members 2..50");
        require(contribution > 0, "contribution=0");
        require(roundDuration >= 60, "round < 60s");

        id = _circles.length;
        Circle storage c = _circles.push();
        c.creator = msg.sender;
        c.contribution = contribution;
        c.roundDuration = roundDuration;
        c.roundDeadline = block.timestamp + roundDuration;
        for (uint256 i = 0; i < n; i++) {
            address m = members[i];
            require(m != address(0), "member=0");
            require(!c.isMember[m], "duplicate member");
            c.isMember[m] = true;
            c.members.push(m);
        }
        emit CircleCreated(id, msg.sender, n, contribution, roundDuration);
    }

    /// @notice Pay this round's fixed contribution. Approve exactly
    ///         `contribution` first — that approval is your spend cap.
    ///         When the last member pays, the pot releases immediately.
    function contribute(uint256 id) external nonReentrant {
        Circle storage c = _live(id);
        require(c.isMember[msg.sender], "not a member");
        require(!c.paid[c.currentRound][msg.sender], "already paid this round");
        c.paid[c.currentRound][msg.sender] = true;
        c.paidThisRound++;
        require(token.transferFrom(msg.sender, address(this), c.contribution), "transferFrom failed");
        emit Contributed(id, c.currentRound, msg.sender, c.contribution);
        if (c.paidThisRound == c.members.length) {
            _release(id, c);
        }
    }

    /// @notice After the round deadline anyone can close the round: the pot
    ///         (only what was actually paid in) goes to the recipient and
    ///         late members are recorded as missed — they forfeit any claim
    ///         on this round and the shortfall is public on-chain.
    function releaseExpired(uint256 id) external nonReentrant {
        Circle storage c = _live(id);
        require(block.timestamp >= c.roundDeadline, "round not expired");
        for (uint256 i = 0; i < c.members.length; i++) {
            address m = c.members[i];
            if (!c.paid[c.currentRound][m]) {
                c.missedRounds[m]++;
                emit RoundMissed(id, c.currentRound, m);
            }
        }
        _release(id, c);
    }

    /// @notice Creator can cancel only before the first pot is released;
    ///         every contribution already paid in round 0 is refunded.
    function cancel(uint256 id) external nonReentrant {
        Circle storage c = _circles[id];
        require(!c.cancelled && !c.completed, "not live");
        require(msg.sender == c.creator, "only creator");
        require(c.currentRound == 0, "first pot already released");
        c.cancelled = true;
        uint256 refunded = 0;
        for (uint256 i = 0; i < c.members.length; i++) {
            address m = c.members[i];
            if (c.paid[0][m]) {
                refunded++;
                require(token.transfer(m, c.contribution), "refund failed");
            }
        }
        emit CircleCancelled(id, refunded);
    }

    function _release(uint256 id, Circle storage c) internal {
        uint256 round = c.currentRound;
        address recipient = c.members[round];
        uint256 pot = c.paidThisRound * c.contribution;
        uint256 paidCount = c.paidThisRound;
        // effects before interaction: advance state first
        c.currentRound = round + 1;
        c.paidThisRound = 0;
        c.roundDeadline = block.timestamp + c.roundDuration;
        bool done = c.currentRound == c.members.length;
        if (done) c.completed = true;
        if (pot > 0) {
            require(token.transfer(recipient, pot), "pot transfer failed");
        }
        emit PotReleased(id, round, recipient, pot, paidCount);
        if (done) emit CircleCompleted(id);
    }

    function _live(uint256 id) internal view returns (Circle storage c) {
        c = _circles[id];
        require(!c.cancelled, "cancelled");
        require(!c.completed, "completed");
    }

    // ---- views for the UI ----
    function getCircle(uint256 id)
        external
        view
        returns (
            address creator,
            address[] memory members,
            uint256 contribution,
            uint256 roundDuration,
            uint256 roundDeadline,
            uint256 currentRound,
            uint256 paidThisRound,
            bool cancelled,
            bool completed
        )
    {
        Circle storage c = _circles[id];
        return (
            c.creator, c.members, c.contribution, c.roundDuration, c.roundDeadline,
            c.currentRound, c.paidThisRound, c.cancelled, c.completed
        );
    }

    function hasPaid(uint256 id, uint256 round, address member) external view returns (bool) {
        return _circles[id].paid[round][member];
    }

    function isMember(uint256 id, address account) external view returns (bool) {
        return _circles[id].isMember[account];
    }

    function missedRounds(uint256 id, address member) external view returns (uint256) {
        return _circles[id].missedRounds[member];
    }
}

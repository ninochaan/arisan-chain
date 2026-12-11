// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ArisanChain} from "../src/ArisanChain.sol";

interface Vm {
    function prank(address) external;
    function warp(uint256) external;
    function expectRevert() external;
}

contract MockUSD8 {
    uint8 public decimals = 6;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address to, uint256 amt) external { balanceOf[to] += amt; }
    function approve(address sp, uint256 amt) external returns (bool) { allowance[msg.sender][sp] = amt; return true; }
    function transfer(address to, uint256 amt) external returns (bool) {
        require(balanceOf[msg.sender] >= amt, "bal");
        balanceOf[msg.sender] -= amt; balanceOf[to] += amt; return true;
    }
    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        require(balanceOf[from] >= amt, "bal");
        require(allowance[from][msg.sender] >= amt, "allow");
        allowance[from][msg.sender] -= amt;
        balanceOf[from] -= amt; balanceOf[to] += amt; return true;
    }
}

contract ArisanChainTest {
    Vm constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);
    MockUSD8 token;
    ArisanChain arisan;
    address a = address(0xA1);
    address b = address(0xB2);
    address c = address(0xC3);
    uint256 constant CONTRIB = 1_000_000; // 1 tUSD8

    function setUp() public {
        token = new MockUSD8();
        arisan = new ArisanChain(address(token));
        address[3] memory ms = [a, b, c];
        for (uint256 i = 0; i < 3; i++) {
            token.mint(ms[i], 10_000_000);
            vm.prank(ms[i]);
            token.approve(address(arisan), type(uint256).max);
        }
    }

    function _circle() internal returns (uint256 id) {
        address[] memory ms = new address[](3);
        ms[0] = a; ms[1] = b; ms[2] = c;
        vm.prank(a);
        id = arisan.createCircle(ms, CONTRIB, 3600);
    }

    function _pay(uint256 id, address who) internal {
        vm.prank(who);
        arisan.contribute(id);
    }

    function testFullRotationEveryoneGetsPotOnce() public {
        uint256 id = _circle();
        for (uint256 round = 0; round < 3; round++) {
            _pay(id, a); _pay(id, b); _pay(id, c);
        }
        // each paid 3, received one pot of 3 -> back to start
        require(token.balanceOf(a) == 10_000_000, "a balance");
        require(token.balanceOf(b) == 10_000_000, "b balance");
        require(token.balanceOf(c) == 10_000_000, "c balance");
        require(token.balanceOf(address(arisan)) == 0, "contract empty");
        (,,,,, uint256 cur,, , bool done) = arisan.getCircle(id);
        require(cur == 3 && done, "completed");
    }

    function testPotReleasesToRoundRecipientOnly() public {
        uint256 id = _circle();
        _pay(id, a); _pay(id, b);
        require(token.balanceOf(a) == 9_000_000, "no early pot");
        _pay(id, c);
        require(token.balanceOf(a) == 12_000_000, "a got pot of 3");
        require(token.balanceOf(b) == 9_000_000, "b paid only");
    }

    function testDoublePayReverts() public {
        uint256 id = _circle();
        _pay(id, a);
        vm.prank(a);
        vm.expectRevert();
        arisan.contribute(id);
    }

    function testNonMemberReverts() public {
        uint256 id = _circle();
        vm.prank(address(0xDEAD));
        vm.expectRevert();
        arisan.contribute(id);
    }

    function testExpiredRoundPaysWhatWasPaidAndMarksMissed() public {
        uint256 id = _circle();
        _pay(id, a); _pay(id, b); // c late
        vm.warp(block.timestamp + 3601);
        arisan.releaseExpired(id);
        require(token.balanceOf(a) == 11_000_000, "pot = 2 paid");
        require(arisan.missedRounds(id, c) == 1, "c missed");
        (,,,,, uint256 cur,,,) = arisan.getCircle(id);
        require(cur == 1, "advanced");
    }

    function testReleaseBeforeDeadlineReverts() public {
        uint256 id = _circle();
        _pay(id, a);
        vm.expectRevert();
        arisan.releaseExpired(id);
    }

    function testCancelRefundsBeforeFirstPot() public {
        uint256 id = _circle();
        _pay(id, a); _pay(id, b);
        vm.prank(a);
        arisan.cancel(id);
        require(token.balanceOf(a) == 10_000_000, "a refunded");
        require(token.balanceOf(b) == 10_000_000, "b refunded");
        require(token.balanceOf(address(arisan)) == 0, "empty");
    }

    function testCancelAfterFirstPotReverts() public {
        uint256 id = _circle();
        _pay(id, a); _pay(id, b); _pay(id, c);
        vm.prank(a);
        vm.expectRevert();
        arisan.cancel(id);
    }

    function testDuplicateMemberReverts() public {
        address[] memory ms = new address[](2);
        ms[0] = a; ms[1] = a;
        vm.expectRevert();
        arisan.createCircle(ms, CONTRIB, 3600);
    }
}

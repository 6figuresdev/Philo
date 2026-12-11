// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Philo} from "../src/Philo.sol";
import {MockERC20, MockSwapper} from "../src/Mocks.sol";

contract PhiloTest is Test {
    MockERC20 usdc;
    MockERC20 aapl;
    MockERC20 nvda;
    MockSwapper swapper;
    Philo philo;

    address fan = address(0xFA11);
    address dj = address(0xD1);
    address mc = address(0xAC);
    address dancers = address(0xDA);
    address sound = address(0x50);

    bytes32 constant SOLO = keccak256("djvibes");
    bytes32 constant CREW = keccak256("djvibes-crew");

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC", 6);
        aapl = new MockERC20("Apple (mock)", "AAPL", 18);
        nvda = new MockERC20("NVIDIA (mock)", "NVDA", 18);
        swapper = new MockSwapper();
        swapper.setPrice(address(aapl), 200e6);
        swapper.setPrice(address(nvda), 100e6);

        philo = new Philo(address(usdc), address(swapper));
        philo.setSupportedStock(address(aapl), true);
        philo.setSupportedStock(address(nvda), true);

        usdc.mint(fan, 1_000e6);
        vm.prank(fan);
        usdc.approve(address(philo), type(uint256).max);
    }

    function _split(address r, uint16 bps) internal pure returns (Philo.Split memory) {
        return Philo.Split(r, bps);
    }

    function _solo() internal {
        Philo.Split[] memory s = new Philo.Split[](1);
        s[0] = _split(dj, 10_000);
        vm.prank(dj);
        philo.createProfile(SOLO, s);
    }

    function _crew() internal {
        Philo.Split[] memory s = new Philo.Split[](4);
        s[0] = _split(dj, 4000);
        s[1] = _split(mc, 2000);
        s[2] = _split(dancers, 2000);
        s[3] = _split(sound, 2000);
        vm.prank(dj);
        philo.createProfile(CREW, s);
    }

    function test_soloTipBecomesPreferredStock() public {
        _solo();
        vm.prank(dj);
        philo.setPreference(address(aapl), false);

        vm.prank(fan);
        philo.tip(SOLO, address(0), 5e6);

        assertEq(philo.claimable(dj, address(aapl)), 0.025e18);

        vm.prank(dj);
        philo.claim(address(aapl));
        assertEq(aapl.balanceOf(dj), 0.025e18);
        assertEq(philo.claimable(dj, address(aapl)), 0);
    }

    function test_crewSplitDistributesByPercentage() public {
        _crew();
        vm.prank(mc);
        philo.setPreference(address(nvda), false);

        vm.prank(fan);
        philo.tip(CREW, address(0), 5e6);

        assertEq(philo.claimable(dj, address(usdc)), 2e6);
        assertEq(philo.claimable(dancers, address(usdc)), 1e6);
        assertEq(philo.claimable(sound, address(usdc)), 1e6);
        assertEq(philo.claimable(mc, address(nvda)), 0.01e18);
    }

    function test_remainderDustGoesToLastRecipient() public {
        Philo.Split[] memory s = new Philo.Split[](3);
        s[0] = _split(dj, 3333);
        s[1] = _split(mc, 3333);
        s[2] = _split(sound, 3334);
        vm.prank(dj);
        philo.createProfile(keccak256("thirds"), s);

        vm.prank(fan);
        philo.tip(keccak256("thirds"), address(0), 101);

        uint256 total = philo.claimable(dj, address(usdc)) + philo.claimable(mc, address(usdc))
            + philo.claimable(sound, address(usdc));
        assertEq(total, 101);
    }

    function test_swapFailureFallsBackToUsdc() public {
        _solo();
        vm.prank(dj);
        philo.setPreference(address(aapl), false);
        swapper.setPrice(address(aapl), 0);

        vm.prank(fan);
        philo.tip(SOLO, address(0), 5e6);

        assertEq(philo.claimable(dj, address(aapl)), 0);
        assertEq(philo.claimable(dj, address(usdc)), 5e6);
    }

    function test_tipperOverrideWhenUnlocked() public {
        _solo();
        vm.prank(dj);
        philo.setPreference(address(aapl), false);

        vm.prank(fan);
        philo.tip(SOLO, address(nvda), 5e6);

        assertEq(philo.claimable(dj, address(nvda)), 0.05e18);
        assertEq(philo.claimable(dj, address(aapl)), 0);
    }

    function test_lockedPreferenceIgnoresOverride() public {
        _solo();
        vm.prank(dj);
        philo.setPreference(address(aapl), true);

        vm.prank(fan);
        philo.tip(SOLO, address(nvda), 5e6);

        assertEq(philo.claimable(dj, address(aapl)), 0.025e18);
        assertEq(philo.claimable(dj, address(nvda)), 0);
    }

    function test_unsupportedOverrideIgnored() public {
        _solo();
        MockERC20 junk = new MockERC20("Junk", "JNK", 18);
        vm.prank(fan);
        philo.tip(SOLO, address(junk), 5e6);
        assertEq(philo.claimable(dj, address(usdc)), 5e6);
    }

    function test_badSplitsRevert() public {
        Philo.Split[] memory s = new Philo.Split[](2);
        s[0] = _split(dj, 5000);
        s[1] = _split(mc, 4000);
        vm.expectRevert(bytes("BAD_BPS"));
        philo.createProfile(keccak256("bad"), s);
    }

    function test_cannotTakeExistingId() public {
        _solo();
        Philo.Split[] memory s = new Philo.Split[](1);
        s[0] = _split(mc, 10_000);
        vm.expectRevert(bytes("ID_TAKEN"));
        philo.createProfile(SOLO, s);
    }

    function test_onlyProfileOwnerCanUpdateSplits() public {
        _solo();
        Philo.Split[] memory s = new Philo.Split[](1);
        s[0] = _split(mc, 10_000);
        vm.expectRevert(bytes("NOT_PROFILE_OWNER"));
        philo.updateSplits(SOLO, s);
    }

    function test_cannotSetUnsupportedPreference() public {
        vm.prank(dj);
        vm.expectRevert(bytes("UNSUPPORTED_STOCK"));
        philo.setPreference(address(0xBEEF), false);
    }

    function test_tipToMissingProfileReverts() public {
        vm.prank(fan);
        vm.expectRevert(bytes("NO_PROFILE"));
        philo.tip(keccak256("nobody"), address(0), 1e6);
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {Philo} from "../src/Philo.sol";
import {MockERC20, MockSwapper} from "../src/Mocks.sol";

contract Deploy is Script {
    function run() external {
        vm.startBroadcast();

        MockERC20 usdc = new MockERC20("USD Coin (mock)", "USDC", 6);
        MockERC20 nvda = new MockERC20("NVIDIA (mock)", "NVDA", 18);
        MockERC20 aapl = new MockERC20("Apple (mock)", "AAPL", 18);
        MockERC20 tsla = new MockERC20("Tesla (mock)", "TSLA", 18);
        MockERC20 msft = new MockERC20("Microsoft (mock)", "MSFT", 18);

        MockSwapper swapper = new MockSwapper();
        swapper.setPrice(address(nvda), 180e6);
        swapper.setPrice(address(aapl), 200e6);
        swapper.setPrice(address(tsla), 250e6);
        swapper.setPrice(address(msft), 420e6);

        Philo philo = new Philo(address(usdc), address(swapper));
        philo.setSupportedStock(address(nvda), true);
        philo.setSupportedStock(address(aapl), true);
        philo.setSupportedStock(address(tsla), true);
        philo.setSupportedStock(address(msft), true);

        vm.stopBroadcast();

        console.log("USDC   ", address(usdc));
        console.log("NVDA   ", address(nvda));
        console.log("AAPL   ", address(aapl));
        console.log("TSLA   ", address(tsla));
        console.log("MSFT   ", address(msft));
        console.log("Swapper", address(swapper));
        console.log("Philo  ", address(philo));
    }
}

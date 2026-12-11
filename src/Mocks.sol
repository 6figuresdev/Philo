// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "./Philo.sol";

/// @notice TESTNET ONLY. Open-mint token used as mock USDC and mock tokenized stocks.
contract MockERC20 {
    string public name;
    string public symbol;
    uint8 public immutable decimals;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    constructor(string memory n, string memory s, uint8 d) {
        name = n;
        symbol = s;
        decimals = d;
    }

    function mint(address to, uint256 v) external {
        totalSupply += v;
        balanceOf[to] += v;
        emit Transfer(address(0), to, v);
    }

    function approve(address sp, uint256 v) external returns (bool) {
        allowance[msg.sender][sp] = v;
        emit Approval(msg.sender, sp, v);
        return true;
    }

    function transfer(address to, uint256 v) external returns (bool) {
        _move(msg.sender, to, v);
        return true;
    }

    function transferFrom(address from, address to, uint256 v) external returns (bool) {
        uint256 a = allowance[from][msg.sender];
        if (a != type(uint256).max) {
            require(a >= v, "ALLOWANCE");
            allowance[from][msg.sender] = a - v;
        }
        _move(from, to, v);
        return true;
    }

    function _move(address from, address to, uint256 v) internal {
        require(balanceOf[from] >= v, "BALANCE");
        balanceOf[from] -= v;
        balanceOf[to] += v;
        emit Transfer(from, to, v);
    }
}

/// @notice TESTNET ONLY. Fixed-price swapper that mints mock stock for USDC.
///         price = USDC units (6 decimals) per 1 whole stock token (18 decimals).
contract MockSwapper {
    mapping(address => uint256) public priceUsdc;
    address public admin;

    constructor() {
        admin = msg.sender;
    }

    function setPrice(address stock, uint256 price) external {
        require(msg.sender == admin, "NOT_ADMIN");
        priceUsdc[stock] = price;
    }

    function swap(address tokenIn, address tokenOut, uint256 amountIn, address to) external returns (uint256 out) {
        uint256 p = priceUsdc[tokenOut];
        require(p > 0, "NO_PRICE");
        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        out = (amountIn * 1e18) / p;
        MockERC20(tokenOut).mint(to, out);
    }
}

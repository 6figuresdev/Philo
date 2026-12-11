// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC20 {
    function transfer(address, uint256) external returns (bool);
    function transferFrom(address, address, uint256) external returns (bool);
    function approve(address, uint256) external returns (bool);
    function balanceOf(address) external view returns (uint256);
}

/// @notice Pluggable swap adapter (Uniswap/Aerodrome/issuer mint). Must pull `amountIn`
///         of `tokenIn` from msg.sender and deliver `tokenOut` to `to`.
interface ISwapper {
    function swap(address tokenIn, address tokenOut, uint256 amountIn, address to)
        external
        returns (uint256 amountOut);
}

library SafeTransfer {
    function _call(address token, bytes memory data) private {
        (bool ok, bytes memory ret) = token.call(data);
        require(ok && (ret.length == 0 || abi.decode(ret, (bool))), "TOKEN_CALL_FAILED");
    }

    function safeTransfer(IERC20 t, address to, uint256 v) internal {
        _call(address(t), abi.encodeCall(IERC20.transfer, (to, v)));
    }

    function safeTransferFrom(IERC20 t, address from, address to, uint256 v) internal {
        _call(address(t), abi.encodeCall(IERC20.transferFrom, (from, to, v)));
    }

    function safeApprove(IERC20 t, address spender, uint256 v) internal {
        _call(address(t), abi.encodeCall(IERC20.approve, (spender, v)));
    }
}

/// @title Philo - QR-powered stock tipping with automatic multi-recipient splits
contract Philo {
    using SafeTransfer for IERC20;

    uint256 public constant BPS = 10_000;
    uint256 public constant MAX_RECIPIENTS = 10;

    struct Split {
        address recipient;
        uint16 bps;
    }

    struct Profile {
        address owner;
        Split[] splits;
    }

    IERC20 public immutable usdc;
    address public owner;
    address public swapper;
    address public defaultStock;

    mapping(address => bool) public supportedStock;
    mapping(bytes32 => Profile) private _profiles;
    mapping(address => address) public preferredStock;
    mapping(address => bool) public lockStock;
    mapping(address => mapping(address => uint256)) public claimable;

    uint256 private _lock = 1;

    event ProfileCreated(bytes32 indexed id, address indexed owner, Split[] splits);
    event SplitsUpdated(bytes32 indexed id, Split[] splits);
    event Tipped(bytes32 indexed id, address indexed tipper, uint256 usdcAmount);
    event Credited(address indexed recipient, address indexed token, uint256 amount, uint256 usdcValue);
    event Claimed(address indexed recipient, address indexed token, uint256 amount);
    event PreferenceSet(address indexed recipient, address indexed token, bool locked);
    event StockSupportSet(address indexed token, bool supported);

    modifier onlyOwner() {
        require(msg.sender == owner, "NOT_OWNER");
        _;
    }

    modifier nonReentrant() {
        require(_lock == 1, "REENTRANT");
        _lock = 2;
        _;
        _lock = 1;
    }

    constructor(address usdc_, address swapper_) {
        require(usdc_ != address(0), "ZERO_USDC");
        usdc = IERC20(usdc_);
        swapper = swapper_;
        owner = msg.sender;
        defaultStock = usdc_;
    }

    function createProfile(bytes32 id, Split[] calldata splits) external {
        require(_profiles[id].owner == address(0), "ID_TAKEN");
        _validate(splits);
        Profile storage p = _profiles[id];
        p.owner = msg.sender;
        for (uint256 i; i < splits.length; i++) p.splits.push(splits[i]);
        emit ProfileCreated(id, msg.sender, splits);
    }

    function updateSplits(bytes32 id, Split[] calldata splits) external {
        Profile storage p = _profiles[id];
        require(p.owner == msg.sender, "NOT_PROFILE_OWNER");
        _validate(splits);
        delete p.splits;
        for (uint256 i; i < splits.length; i++) p.splits.push(splits[i]);
        emit SplitsUpdated(id, splits);
    }

    function getProfile(bytes32 id) external view returns (address profileOwner, Split[] memory splits) {
        Profile storage p = _profiles[id];
        return (p.owner, p.splits);
    }

    function _validate(Split[] calldata splits) internal pure {
        require(splits.length > 0 && splits.length <= MAX_RECIPIENTS, "BAD_LENGTH");
        uint256 sum;
        for (uint256 i; i < splits.length; i++) {
            require(splits[i].recipient != address(0), "ZERO_RECIPIENT");
            require(splits[i].bps > 0, "ZERO_BPS");
            sum += splits[i].bps;
        }
        require(sum == BPS, "BAD_BPS");
    }

    function setPreference(address token, bool locked) external {
        require(token == address(0) || supportedStock[token] || token == address(usdc), "UNSUPPORTED_STOCK");
        preferredStock[msg.sender] = token;
        lockStock[msg.sender] = locked;
        emit PreferenceSet(msg.sender, token, locked);
    }

    function tip(bytes32 id, address stockOverride, uint256 amount) external nonReentrant {
        Profile storage p = _profiles[id];
        require(p.owner != address(0), "NO_PROFILE");
        require(amount > 0, "ZERO_AMOUNT");

        usdc.safeTransferFrom(msg.sender, address(this), amount);

        uint256 n = p.splits.length;
        uint256 distributed;
        for (uint256 i; i < n; i++) {
            Split memory s = p.splits[i];
            uint256 share = i == n - 1 ? amount - distributed : (amount * s.bps) / BPS;
            distributed += share;
            _credit(s.recipient, share, stockOverride);
        }
        emit Tipped(id, msg.sender, amount);
    }

    function _credit(address recipient, uint256 share, address stockOverride) internal {
        address token = _pickStock(recipient, stockOverride);
        if (token != address(usdc) && swapper != address(0)) {
            uint256 got = _trySwap(token, share);
            if (got > 0) {
                claimable[recipient][token] += got;
                emit Credited(recipient, token, got, share);
                return;
            }
        }
        claimable[recipient][address(usdc)] += share;
        emit Credited(recipient, address(usdc), share, share);
    }

    function _pickStock(address recipient, address stockOverride) internal view returns (address) {
        if (stockOverride != address(0) && !lockStock[recipient] && _ok(stockOverride)) return stockOverride;
        address pref = preferredStock[recipient];
        if (pref != address(0) && _ok(pref)) return pref;
        return defaultStock;
    }

    function _ok(address t) internal view returns (bool) {
        return supportedStock[t] || t == address(usdc);
    }

    function _trySwap(address token, uint256 amountIn) internal returns (uint256 got) {
        uint256 beforeBal = IERC20(token).balanceOf(address(this));
        usdc.safeApprove(swapper, amountIn);
        try ISwapper(swapper).swap(address(usdc), token, amountIn, address(this)) returns (uint256) {
            got = IERC20(token).balanceOf(address(this)) - beforeBal;
        } catch {
            got = 0;
        }
        usdc.safeApprove(swapper, 0);
    }

    function claim(address token) external nonReentrant {
        uint256 amt = claimable[msg.sender][token];
        require(amt > 0, "NOTHING_TO_CLAIM");
        claimable[msg.sender][token] = 0;
        IERC20(token).safeTransfer(msg.sender, amt);
        emit Claimed(msg.sender, token, amt);
    }

    function setSupportedStock(address token, bool ok) external onlyOwner {
        supportedStock[token] = ok;
        emit StockSupportSet(token, ok);
    }

    function setDefaultStock(address token) external onlyOwner {
        require(_ok(token), "UNSUPPORTED_STOCK");
        defaultStock = token;
    }

    function setSwapper(address s) external onlyOwner {
        swapper = s;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "ZERO_OWNER");
        owner = newOwner;
    }
}

// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IERC20} from '@openzeppelin/contracts/interfaces/IERC20.sol';
import {IERC1271} from '@openzeppelin/contracts/interfaces/IERC1271.sol';
import {SafeERC20} from '@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol';
import {AccessControlUpgradeable} from '@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol';
import {PausableUpgradeable} from '@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol';
import {Initializable} from '@openzeppelin/contracts/proxy/utils/Initializable.sol';
import {Math} from '@openzeppelin/contracts/utils/math/Math.sol';
import {MessageHashUtils} from '@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol';
import {ECDSA} from '@openzeppelin/contracts/utils/cryptography/ECDSA.sol';
import {AttestationLib} from '@circle-gateway/src/lib/AttestationLib.sol';
import {BurnIntentLib} from '@circle-gateway/src/lib/BurnIntentLib.sol';
import {TransferSpecLib} from '@circle-gateway/src/lib/TransferSpecLib.sol';
import {AddressLib} from '@circle-gateway/src/lib/AddressLib.sol';
import {Cursor} from '@circle-gateway/src/lib/Cursor.sol';
import {IHub} from 'aave-v4/hub/interfaces/IHub.sol';
import {PercentageMath} from 'aave-v4/libraries/math/PercentageMath.sol';

import {IGatewayMinter} from './interfaces/IGatewayMinter.sol';
import {IGatewayWallet} from './interfaces/IGatewayWallet.sol';
import {ILiquidityBufferController} from './interfaces/ILiquidityBufferController.sol';

contract LiquidityBufferController is
  Initializable,
  AccessControlUpgradeable,
  PausableUpgradeable,
  ILiquidityBufferController
{
  using SafeERC20 for IERC20;
  using TransferSpecLib for bytes29;
  using PercentageMath for uint256;

  /// @inheritdoc ILiquidityBufferController
  bytes32 public constant KEEPER_ROLE = keccak256('KEEPER_ROLE');

  /// @inheritdoc ILiquidityBufferController
  bytes32 public constant PAUSER_ROLE = keccak256('PAUSER_ROLE');

  /// @inheritdoc ILiquidityBufferController
  IGatewayWallet public immutable GATEWAY_WALLET;

  /// @inheritdoc ILiquidityBufferController
  IGatewayMinter public immutable GATEWAY_MINTER;

  /// @inheritdoc ILiquidityBufferController
  uint32 public immutable DOMAIN;

  /// @inheritdoc ILiquidityBufferController
  IHub public immutable HUB;

  /// @inheritdoc ILiquidityBufferController
  IERC20 public immutable USDC;

  /// @inheritdoc ILiquidityBufferController
  uint256 public immutable ASSET_ID;

  /// @custom:storage-location erc7201:liquiditybuffer.storage.LiquidityBufferController
  struct LiquidityBufferControllerStorage {
    /// @dev Minimum time that must elapse between sweeps (in seconds)
    uint256 sweepMinDelay;
    /// @dev Timestamp of last sweep
    uint256 lastSweepTimestamp;
    /// @dev Liquid buffer of idle funds on Hub (in BPS)
    uint256 liquidBufferBps;
    /// @dev Exposure cap (in absolute terms)
    uint256 exposureCapAbs;
    /// @dev Exposure cap (in BPS of supplied assets)
    uint256 exposureCapBps;
    /// @dev Maximum fee payable to the Gateway operator on a withdrawal (in absolute terms)
    uint256 maxFee;
  }

  /// @dev The storage slot for the LiquidityBufferController storage struct.
  bytes32 private constant NAMESPACE_SLOT =
    // keccak256(abi.encode(uint256(keccak256("liquiditybuffer.storage.LiquidityBufferController")) - 1)) & ~bytes32(uint256(0xff))
    0x3b2b234fed36abf046bfb4ad0b313d656fb25931db6d02ffca2d1db58f59a500;

  /// @dev Loads the LiquidityBufferController storage struct.
  function _getLiquidityBufferControllerStorage()
    private
    pure
    returns (LiquidityBufferControllerStorage storage $)
  {
    assembly ('memory-safe') {
      $.slot := NAMESPACE_SLOT
    }
  }

  /// @dev Sets the immutable protocol addresses and locks the implementation. The
  /// resulting contract is inert until {initialize} is called on a proxy in front of it.
  /// @param gatewayWallet The address of the Circle Gateway wallet
  /// @param gatewayMinter The address of the Circle Gateway minter
  /// @param hub The address of the Hub
  /// @param usdc The address of the USDC token
  constructor(address gatewayWallet, address gatewayMinter, address hub, address usdc) {
    require(
      gatewayWallet != address(0) &&
        gatewayMinter != address(0) &&
        hub != address(0) &&
        usdc != address(0),
      InvalidZeroAddress()
    );
    require(gatewayWallet != gatewayMinter, InvalidGatewayConfiguration());

    GATEWAY_WALLET = IGatewayWallet(gatewayWallet);
    GATEWAY_MINTER = IGatewayMinter(gatewayMinter);
    HUB = IHub(hub);
    USDC = IERC20(usdc);
    ASSET_ID = IHub(hub).getAssetId(usdc);
    DOMAIN = IGatewayWallet(gatewayWallet).domain();

    require(IGatewayMinter(gatewayMinter).domain() == DOMAIN, InvalidDomain());
    require(
      IGatewayWallet(gatewayWallet).domainSeparator() != bytes32(0),
      InvalidGatewayConfiguration()
    );
    require(IGatewayWallet(gatewayWallet).isTokenSupported(usdc), InvalidGatewayConfiguration());
    require(IGatewayMinter(gatewayMinter).isTokenSupported(usdc), InvalidGatewayConfiguration());

    _disableInitializers();
  }

  /// @inheritdoc ILiquidityBufferController
  function initialize(
    address admin,
    uint256 sweepMinDelay,
    uint256 exposureCapAbs,
    uint256 exposureCapBps,
    uint256 maxFee,
    uint256 liquidBufferBps
  ) external initializer {
    require(admin != address(0), InvalidZeroAddress());

    __AccessControl_init();
    __Pausable_init();

    _grantRole(DEFAULT_ADMIN_ROLE, admin);
    _grantRole(KEEPER_ROLE, admin);
    _grantRole(PAUSER_ROLE, admin);

    _setSweepMinDelay(sweepMinDelay);
    _setExposureCapAbs(exposureCapAbs);
    _setExposureCapBps(exposureCapBps);
    _setMaxFee(maxFee);
    _setLiquidBufferBps(liquidBufferBps);
  }

  /// @inheritdoc ILiquidityBufferController
  function sweepExcess(uint256 amount) external onlyRole(KEEPER_ROLE) whenNotPaused {
    LiquidityBufferControllerStorage storage $ = _getLiquidityBufferControllerStorage();

    require(block.timestamp >= $.lastSweepTimestamp + $.sweepMinDelay, SweepMinDelayNotElapsed());
    require(amount > 0, InvalidAmount());
    require(amount <= _getSweepableExcess(), ExposureCapExceeded());

    $.lastSweepTimestamp = block.timestamp;

    HUB.sweep(ASSET_ID, amount);
    USDC.forceApprove(address(GATEWAY_WALLET), amount);
    GATEWAY_WALLET.deposit(address(USDC), amount);

    emit ExcessSwept(amount);
  }

  /// @inheritdoc ILiquidityBufferController
  function replenishBuffer(
    uint256 amount,
    bytes memory attestationPayload,
    bytes memory signature
  ) external onlyRole(KEEPER_ROLE) whenNotPaused {
    require(amount > 0, InvalidAmount());

    uint256 fee = _getLiquidityBufferControllerStorage().maxFee;
    uint256 total = amount + fee;
    require(total <= HUB.getAssetSwept(ASSET_ID), InsufficientLiquidity());

    _validateAttestation(attestationPayload, amount);

    GATEWAY_MINTER.gatewayMint(attestationPayload, signature);

    if (fee > 0) {
      USDC.safeTransferFrom(msg.sender, address(this), fee);
    }

    USDC.safeTransfer(address(HUB), total);
    HUB.reclaim(ASSET_ID, total);

    emit BufferReplenished(amount, fee);
  }

  /// @inheritdoc ILiquidityBufferController
  function initiateWithdrawal() external onlyRole(DEFAULT_ADMIN_ROLE) whenPaused {
    _requireNoPendingWithdrawal();

    uint256 amount = Math.min(_availableBalance(), HUB.getAssetSwept(ASSET_ID));

    require(amount > 0, InvalidAmount());

    GATEWAY_WALLET.initiateWithdrawal(address(USDC), amount);

    emit WithdrawalInitiated(amount);
  }

  /// @inheritdoc ILiquidityBufferController
  function withdraw() external onlyRole(DEFAULT_ADMIN_ROLE) {
    uint256 amount = _withdrawingBalance();

    require(amount > 0, NoWithdrawalInProcess());

    GATEWAY_WALLET.withdraw(address(USDC));
    USDC.safeTransfer(address(HUB), amount);
    HUB.reclaim(ASSET_ID, amount);

    emit WithdrawalCompleted(amount);
  }

  /// @inheritdoc ILiquidityBufferController
  function pause() external onlyRole(PAUSER_ROLE) {
    _pause();
  }

  /// @inheritdoc ILiquidityBufferController
  function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
    require(_withdrawingBalance() == 0, WithdrawalInProcess());

    _unpause();
  }

  /// @inheritdoc ILiquidityBufferController
  function setSweepMinDelay(uint256 sweepMinDelay_) external onlyRole(DEFAULT_ADMIN_ROLE) {
    _setSweepMinDelay(sweepMinDelay_);
  }

  /// @inheritdoc ILiquidityBufferController
  function setLiquidBufferBps(uint256 liquidBufferBps_) external onlyRole(DEFAULT_ADMIN_ROLE) {
    _setLiquidBufferBps(liquidBufferBps_);
  }

  /// @inheritdoc ILiquidityBufferController
  function setMaxFee(uint256 maxFee_) external onlyRole(DEFAULT_ADMIN_ROLE) whenPaused {
    _setMaxFee(maxFee_);
  }

  /// @inheritdoc ILiquidityBufferController
  function setExposureCapAbs(uint256 newExposureCapAbs) external onlyRole(DEFAULT_ADMIN_ROLE) {
    _setExposureCapAbs(newExposureCapAbs);
  }

  /// @inheritdoc ILiquidityBufferController
  function setExposureCapBps(uint256 newExposureCapBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
    _setExposureCapBps(newExposureCapBps);
  }

  /// @inheritdoc ILiquidityBufferController
  function getSweepableExcess() external view returns (uint256) {
    return _getSweepableExcess();
  }

  /// @inheritdoc ILiquidityBufferController
  function getSweptAmount() external view returns (uint256) {
    return HUB.getAssetSwept(ASSET_ID);
  }

  /// @inheritdoc ILiquidityBufferController
  function getSweepMinDelay() external view returns (uint256) {
    return _getLiquidityBufferControllerStorage().sweepMinDelay;
  }

  /// @inheritdoc ILiquidityBufferController
  function getLastSweepTimestamp() external view returns (uint256) {
    return _getLiquidityBufferControllerStorage().lastSweepTimestamp;
  }

  /// @inheritdoc ILiquidityBufferController
  function getMaxFee() external view returns (uint256) {
    return _getLiquidityBufferControllerStorage().maxFee;
  }

  /// @inheritdoc ILiquidityBufferController
  function getExposureCapAbs() external view returns (uint256) {
    return _getLiquidityBufferControllerStorage().exposureCapAbs;
  }

  /// @inheritdoc ILiquidityBufferController
  function getExposureCapBps() external view returns (uint256) {
    return _getLiquidityBufferControllerStorage().exposureCapBps;
  }

  /// @inheritdoc ILiquidityBufferController
  function getLiquidBufferBps() external view returns (uint256) {
    return _getLiquidityBufferControllerStorage().liquidBufferBps;
  }

  /// @inheritdoc ILiquidityBufferController
  function isValidSignature(
    bytes32 hash,
    bytes calldata signatureData
  ) external view whenNotPaused returns (bytes4) {
    (bytes memory keeperSignature, bytes memory burnIntentPayload) = abi.decode(
      signatureData,
      (bytes, bytes)
    );

    bytes32 structHash = BurnIntentLib.getTypedDataHash(burnIntentPayload);
    bytes32 digest = MessageHashUtils.toTypedDataHash(GATEWAY_WALLET.domainSeparator(), structHash);
    require(digest == hash, HashMismatch());

    address recoveredSigner = ECDSA.recover(digest, keeperSignature);
    require(hasRole(KEEPER_ROLE, recoveredSigner), InvalidSignature());

    _validateBurnIntent(burnIntentPayload);

    return IERC1271.isValidSignature.selector;
  }

  /// @dev Sets a new minimum delay between sweeps (in seconds)
  /// @param sweepMinDelay_ The new minimum delay between sweeps (in seconds)
  function _setSweepMinDelay(uint256 sweepMinDelay_) internal {
    require(sweepMinDelay_ > 0, InvalidAmount());

    LiquidityBufferControllerStorage storage $ = _getLiquidityBufferControllerStorage();

    uint256 oldSweepMinDelay = $.sweepMinDelay;
    $.sweepMinDelay = sweepMinDelay_;
    emit SetSweepMinDelay(oldSweepMinDelay, sweepMinDelay_);
  }

  /// @dev Sets the liquid buffer that must be left idle on the Hub (in BPS)
  /// @param liquidBufferBps New liquid buffer (in BPS)
  function _setLiquidBufferBps(uint256 liquidBufferBps) internal {
    require(
      liquidBufferBps > 0 && liquidBufferBps < PercentageMath.PERCENTAGE_FACTOR,
      InvalidAmount()
    );

    LiquidityBufferControllerStorage storage $ = _getLiquidityBufferControllerStorage();

    uint256 oldLiquidBufferBps = $.liquidBufferBps;
    $.liquidBufferBps = liquidBufferBps;
    emit SetLiquidBufferBps(oldLiquidBufferBps, liquidBufferBps);
  }

  /// @dev Sets the maximum fee payable to the Gateway operator on a withdrawal
  /// Can be set to 0 to reject any fee-bearing withdrawal
  /// @param maxFee_ The new maximum fee (in absolute terms)
  function _setMaxFee(uint256 maxFee_) internal {
    LiquidityBufferControllerStorage storage $ = _getLiquidityBufferControllerStorage();

    uint256 oldMaxFee = $.maxFee;
    $.maxFee = maxFee_;
    emit SetMaxFee(oldMaxFee, maxFee_);
  }

  /// @dev Sets the exposure cap (in absolute terms)
  /// Can be set to 0 to sunset LiquidityBufferController
  /// @param newExposureCapAbs The new exposure cap
  function _setExposureCapAbs(uint256 newExposureCapAbs) internal {
    LiquidityBufferControllerStorage storage $ = _getLiquidityBufferControllerStorage();

    uint256 oldExposureCapAbs = $.exposureCapAbs;
    $.exposureCapAbs = newExposureCapAbs;
    emit SetExposureCapAbs(oldExposureCapAbs, newExposureCapAbs);
  }

  /// @dev Sets the exposure cap (in BPS of supplied assets)
  /// @param newExposureCapBps The new exposure cap
  function _setExposureCapBps(uint256 newExposureCapBps) internal {
    require(
      newExposureCapBps > 0 && newExposureCapBps < PercentageMath.PERCENTAGE_FACTOR,
      InvalidAmount()
    );

    LiquidityBufferControllerStorage storage $ = _getLiquidityBufferControllerStorage();

    uint256 oldExposureCapBps = $.exposureCapBps;
    $.exposureCapBps = newExposureCapBps;
    emit SetExposureCapBps(oldExposureCapBps, newExposureCapBps);
  }

  /// @dev Refuses to stack a withdrawal on top of another. Checked before sizing the amount, as a
  /// pending withdrawal leaves the available balance empty and would otherwise surface as an
  /// empty-amount error instead
  function _requireNoPendingWithdrawal() internal view {
    require(_withdrawingBalance() == 0, WithdrawalInProcess());
  }

  /// @dev The Gateway balance still backing the Hub's swept amount
  function _availableBalance() internal view returns (uint256) {
    return GATEWAY_WALLET.availableBalance(address(USDC), address(this));
  }

  /// @dev The Gateway balance reserved by an in-progress withdrawal
  function _withdrawingBalance() internal view returns (uint256) {
    return GATEWAY_WALLET.withdrawingBalance(address(USDC), address(this));
  }

  /// @dev Calculates the amount currently available to sweep
  function _getSweepableExcess() internal view returns (uint256) {
    uint256 supplied = HUB.getAddedAssets(ASSET_ID);
    LiquidityBufferControllerStorage storage $ = _getLiquidityBufferControllerStorage();

    // This is the amount of idle assets on Hub that can be
    // swept without violating the liquid buffer (percentage
    // of supplied assets that must always remain idle on Hub).
    uint256 freeIdle;
    {
      uint256 liquidBuffer = supplied.percentMulUp($.liquidBufferBps);
      uint256 idle = HUB.getAssetLiquidity(ASSET_ID);
      freeIdle = Math.saturatingSub(idle, liquidBuffer);
    }
    // This is the maximum amount that can be swept without
    // exceeding the exposure cap.
    uint256 residualExposureCap;
    {
      uint256 exposureCapRel = supplied.percentMulDown($.exposureCapBps);
      uint256 cap = Math.min($.exposureCapAbs, exposureCapRel);
      uint256 swept = HUB.getAssetSwept(ASSET_ID);
      residualExposureCap = Math.saturatingSub(cap, swept);
    }

    // We conservatively return the minimum of the two amounts.
    return Math.min(freeIdle, residualExposureCap);
  }

  /// @dev Validates an attestation that was signed to withdraw funds
  /// @param attestationPayload Payload containing signed transfer specification
  /// @param amount Amount of token to withdraw
  function _validateAttestation(bytes memory attestationPayload, uint256 amount) internal view {
    Cursor memory cursor = AttestationLib.cursor(attestationPayload);
    require(cursor.numElements == 1, InvalidElementCount());

    bytes29 spec = AttestationLib.getTransferSpec(AttestationLib.next(cursor));
    _validateTransferSpec(address(USDC), spec);

    require(spec.getValue() == amount, InvalidMintAmount());
  }

  /// @dev Validates a withdrawal (BurnIntent) prior to signing an attestation
  /// @param burnIntentPayload Payload containing withdrawal specification
  function _validateBurnIntent(bytes memory burnIntentPayload) internal view {
    Cursor memory cursor = BurnIntentLib.cursor(burnIntentPayload);
    require(cursor.numElements == 1, InvalidElementCount());

    bytes29 intent = BurnIntentLib.next(cursor);
    bytes29 spec = BurnIntentLib.getTransferSpec(intent);
    _validateTransferSpec(address(USDC), spec);

    uint256 maxFee = _getLiquidityBufferControllerStorage().maxFee;
    uint256 intentMaxFee = BurnIntentLib.getMaxFee(intent);
    require(intentMaxFee <= maxFee, MaxFeeExceeded());

    require(spec.getValue() + maxFee <= HUB.getAssetSwept(ASSET_ID), BurnIntentExceedsBalance());
  }

  /// @dev Validates the parameters of a withdrawal (BurnIntent)
  /// @param token Address of the token to withdraw
  /// @param spec The bytes29 representation of the burn intent
  function _validateTransferSpec(address token, bytes29 spec) internal view {
    bytes32 expectedToken = AddressLib._addressToBytes32(token);
    bytes32 self = AddressLib._addressToBytes32(address(this));

    require(spec.getValue() > 0, InvalidAmount());
    require(spec.getHookDataLength() == 0, InvalidHookData());
    require(spec.getSourceDomain() == spec.getDestinationDomain(), CrossChainTransferNotAllowed());
    require(spec.getSourceDomain() == DOMAIN, InvalidDomain());
    require(
      spec.getSourceContract() == AddressLib._addressToBytes32(address(GATEWAY_WALLET)),
      InvalidSourceContract()
    );
    require(
      spec.getDestinationContract() == AddressLib._addressToBytes32(address(GATEWAY_MINTER)),
      InvalidDestinationContract()
    );
    require(spec.getSourceToken() == expectedToken, InvalidSourceToken());
    require(spec.getDestinationToken() == expectedToken, InvalidDestinationToken());
    require(spec.getSourceDepositor() == self, InvalidDepositor());
    require(spec.getDestinationRecipient() == self, InvalidRecipient());
    require(spec.getSourceSigner() == self, InvalidSigner());
    require(spec.getDestinationCaller() == self, InvalidDestinationCaller());
  }
}

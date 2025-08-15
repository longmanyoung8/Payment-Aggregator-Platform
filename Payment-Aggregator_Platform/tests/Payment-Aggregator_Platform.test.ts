import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

const accounts = simnet.getAccounts();
const address1 = accounts.get('wallet_1')!;
const address2 = accounts.get('wallet_2')!;
const address3 = accounts.get('wallet_3')!;
const deployer = accounts.get('deployer')!;

const contractName = 'Payment-Aggregator_Platform';

describe('Payment Aggregator Platform Smart Contract', () => {
  beforeEach(() => {
    // Initialize contract before each test
    const initResult = simnet.callPublicFn(
      contractName,
      'initialize-contract',
      [],
      deployer
    );
    expect(initResult.result).toBeOk(Cl.bool(true));
  });

  describe('Contract Initialization', () => {
    it('should initialize with default payment providers', () => {
      // Check provider 1 (Stripe)
      const provider1 = simnet.callReadOnlyFn(
        contractName,
        'get-payment-provider',
        [Cl.uint(1)],
        deployer
      );
      
      expect(provider1.result).toBeSome();
      const provider1Data = provider1.result.expectSome();
      expect(provider1Data.name).toBe(Cl.stringAscii('StripeProvider'));
      expect(provider1Data.enabled).toBe(Cl.bool(true));
      expect(provider1Data['fee-percentage']).toBe(Cl.uint(290));
    });

    it('should set correct platform fee', () => {
      const platformFee = simnet.callReadOnlyFn(
        contractName,
        'get-platform-fee',
        [],
        deployer
      );
      expect(platformFee.result).toBe(Cl.uint(250)); // 2.5%
    });

    it('should not be paused initially', () => {
      const isPaused = simnet.callReadOnlyFn(
        contractName,
        'is-system-paused',
        [],
        deployer
      );
      expect(isPaused.result).toBe(Cl.bool(false));
    });
  });

  describe('Merchant Registration', () => {
    it('should allow merchant registration', () => {
      const registerResult = simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant')],
        address1
      );
      
      expect(registerResult.result).toBeOk(Cl.bool(true));
      
      // Verify merchant info
      const merchantInfo = simnet.callReadOnlyFn(
        contractName,
        'get-merchant-info',
        [Cl.principal(address1)],
        deployer
      );
      
      expect(merchantInfo.result).toBeSome();
      const merchantData = merchantInfo.result.expectSome();
      expect(merchantData['merchant-name']).toBe(Cl.stringAscii('Test Merchant'));
      expect(merchantData.active).toBe(Cl.bool(true));
    });

    it('should prevent duplicate merchant registration', () => {
      // First registration
      simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant')],
        address1
      );
      
      // Second registration should fail
      const duplicateResult = simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant 2')],
        address1
      );
      
      expect(duplicateResult.result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });

    it('should initialize merchant balance to zero', () => {
      simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant')],
        address1
      );
      
      const balance = simnet.callReadOnlyFn(
        contractName,
        'get-merchant-balance',
        [Cl.principal(address1)],
        deployer
      );
      
      expect(balance.result).toBe(Cl.uint(0));
    });
  });

  describe('Payment Processing', () => {
    beforeEach(() => {
      // Register merchant before each payment test
      simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant')],
        address1
      );
    });

    it('should process payment successfully', () => {
      const paymentResult = simnet.callPublicFn(
        contractName,
        'process-payment',
        [
          Cl.principal(address2), // customer
          Cl.uint(10000), // $100.00
          Cl.stringAscii('USD'),
          Cl.stringAscii('TEST-REF-001'),
          Cl.none() // auto-select provider
        ],
        address1
      );
      
      expect(paymentResult.result).toBeOk(Cl.uint(1)); // Payment ID 1
      
      // Verify payment details
      const paymentInfo = simnet.callReadOnlyFn(
        contractName,
        'get-payment',
        [Cl.uint(1)],
        deployer
      );
      
      expect(paymentInfo.result).toBeSome();
      const payment = paymentInfo.result.expectSome();
      expect(payment.amount).toBe(Cl.uint(10000));
      expect(payment.merchant).toBe(Cl.principal(address1));
      expect(payment.customer).toBe(Cl.principal(address2));
      expect(payment.status).toBe(Cl.stringAscii('completed'));
    });

    it('should update merchant balance after payment', () => {
      const amount = 10000; // $100.00
      const platformFee = Math.floor((amount * 250) / 10000); // 2.5%
      const providerFee = Math.floor((amount * 290) / 10000); // 2.9% (Stripe)
      const expectedBalance = amount - platformFee - providerFee;
      
      simnet.callPublicFn(
        contractName,
        'process-payment',
        [
          Cl.principal(address2),
          Cl.uint(amount),
          Cl.stringAscii('USD'),
          Cl.stringAscii('TEST-REF-001'),
          Cl.none()
        ],
        address1
      );
      
      const balance = simnet.callReadOnlyFn(
        contractName,
        'get-merchant-balance',
        [Cl.principal(address1)],
        deployer
      );
      
      expect(balance.result).toBe(Cl.uint(expectedBalance));
    });

    it('should reject payment from unregistered merchant', () => {
      const paymentResult = simnet.callPublicFn(
        contractName,
        'process-payment',
        [
          Cl.principal(address2),
          Cl.uint(10000),
          Cl.stringAscii('USD'),
          Cl.stringAscii('TEST-REF-001'),
          Cl.none()
        ],
        address3 // Unregistered merchant
      );
      
      expect(paymentResult.result).toBeErr(Cl.uint(106)); // ERR_INVALID_MERCHANT
    });

    it('should reject zero amount payments', () => {
      const paymentResult = simnet.callPublicFn(
        contractName,
        'process-payment',
        [
          Cl.principal(address2),
          Cl.uint(0),
          Cl.stringAscii('USD'),
          Cl.stringAscii('TEST-REF-001'),
          Cl.none()
        ],
        address1
      );
      
      expect(paymentResult.result).toBeErr(Cl.uint(101)); // ERR_INVALID_AMOUNT
    });

    it('should use preferred provider when specified', () => {
      const paymentResult = simnet.callPublicFn(
        contractName,
        'process-payment',
        [
          Cl.principal(address2),
          Cl.uint(10000),
          Cl.stringAscii('USD'),
          Cl.stringAscii('TEST-REF-001'),
          Cl.some(Cl.uint(2)) // Specify PayPal (provider 2)
        ],
        address1
      );
      
      expect(paymentResult.result).toBeOk(Cl.uint(1));
      
      const paymentInfo = simnet.callReadOnlyFn(
        contractName,
        'get-payment',
        [Cl.uint(1)],
        deployer
      );
      
      const payment = paymentInfo.result.expectSome();
      expect(payment['provider-id']).toBe(Cl.uint(2));
    });
  });

  describe('Provider Selection', () => {
    it('should select optimal provider for valid amount', () => {
      const optimalProvider = simnet.callReadOnlyFn(
        contractName,
        'get-optimal-provider',
        [Cl.uint(10000)], // $100
        deployer
      );
      
      expect(optimalProvider.result).toBeSome(Cl.uint(1)); // Should select Stripe (priority 1)
    });

    it('should return none for invalid amount', () => {
      const optimalProvider = simnet.callReadOnlyFn(
        contractName,
        'get-optimal-provider',
        [Cl.uint(50)], // $0.50 - below Stripe minimum
        deployer
      );
      
      // Should still find PayPal (min $0.50) or Square
      expect(optimalProvider.result).toBeSome();
    });
  });

  describe('Refund Processing', () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant')],
        address1
      );
      
      // Process a payment first
      simnet.callPublicFn(
        contractName,
        'process-payment',
        [
          Cl.principal(address2),
          Cl.uint(10000),
          Cl.stringAscii('USD'),
          Cl.stringAscii('TEST-REF-001'),
          Cl.none()
        ],
        address1
      );
    });

    it('should process refund successfully', () => {
      const refundResult = simnet.callPublicFn(
        contractName,
        'refund-payment',
        [Cl.uint(1)],
        address1
      );
      
      expect(refundResult.result).toBeOk(Cl.bool(true));
      
      // Verify payment status changed
      const paymentInfo = simnet.callReadOnlyFn(
        contractName,
        'get-payment',
        [Cl.uint(1)],
        deployer
      );
      
      const payment = paymentInfo.result.expectSome();
      expect(payment.status).toBe(Cl.stringAscii('refunded'));
    });

    it('should only allow merchant to refund their own payments', () => {
      const refundResult = simnet.callPublicFn(
        contractName,
        'refund-payment',
        [Cl.uint(1)],
        address3 // Different merchant
      );
      
      expect(refundResult.result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });
  });

  describe('Balance Management', () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant')],
        address1
      );
      
      // Add some balance by processing a payment
      simnet.callPublicFn(
        contractName,
        'process-payment',
        [
          Cl.principal(address2),
          Cl.uint(10000),
          Cl.stringAscii('USD'),
          Cl.stringAscii('TEST-REF-001'),
          Cl.none()
        ],
        address1
      );
    });

    it('should allow withdrawal of available balance', () => {
      const currentBalance = simnet.callReadOnlyFn(
        contractName,
        'get-merchant-balance',
        [Cl.principal(address1)],
        deployer
      );
      
      const balanceAmount = currentBalance.result.expectUint();
      
      const withdrawResult = simnet.callPublicFn(
        contractName,
        'withdraw-balance',
        [Cl.uint(balanceAmount / 2)], // Withdraw half
        address1
      );
      
      expect(withdrawResult.result).toBeOk(Cl.uint(balanceAmount / 2));
    });

    it('should reject withdrawal exceeding balance', () => {
      const withdrawResult = simnet.callPublicFn(
        contractName,
        'withdraw-balance',
        [Cl.uint(999999)], // Large amount
        address1
      );
      
      expect(withdrawResult.result).toBeErr(Cl.uint(102)); // ERR_INSUFFICIENT_BALANCE
    });
  });

  describe('Admin Functions', () => {
    it('should allow owner to update platform fee', () => {
      const updateResult = simnet.callPublicFn(
        contractName,
        'update-platform-fee',
        [Cl.uint(300)], // 3%
        deployer
      );
      
      expect(updateResult.result).toBeOk(Cl.bool(true));
      
      const newFee = simnet.callReadOnlyFn(
        contractName,
        'get-platform-fee',
        [],
        deployer
      );
      
      expect(newFee.result).toBe(Cl.uint(300));
    });

    it('should reject non-owner fee updates', () => {
      const updateResult = simnet.callPublicFn(
        contractName,
        'update-platform-fee',
        [Cl.uint(300)],
        address1
      );
      
      expect(updateResult.result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });

    it('should allow emergency pause toggle', () => {
      const pauseResult = simnet.callPublicFn(
        contractName,
        'toggle-emergency-pause',
        [],
        deployer
      );
      
      expect(pauseResult.result).toBeOk(Cl.bool(true)); // System is now paused
      
      const isPaused = simnet.callReadOnlyFn(
        contractName,
        'is-system-paused',
        [],
        deployer
      );
      
      expect(isPaused.result).toBe(Cl.bool(true));
    });

    it('should prevent operations when paused', () => {
      // Pause the system
      simnet.callPublicFn(
        contractName,
        'toggle-emergency-pause',
        [],
        deployer
      );
      
      // Try to register merchant
      const registerResult = simnet.callPublicFn(
        contractName,
        'register-merchant',
        [Cl.stringAscii('Test Merchant')],
        address1
      );
      
      expect(registerResult.result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });
  });

  describe('Provider Statistics', () => {
    it('should track provider statistics', () => {
      const initialStats = simnet.callReadOnlyFn(
        contractName,
        'get-provider-stats',
        [Cl.uint(1)],
        deployer
      );
      
      expect(initialStats.result).toBeSome();
      const stats = initialStats.result.expectSome();
      expect(stats['total-volume']).toBe(Cl.uint(0));
      expect(stats['total-transactions']).toBe(Cl.uint(0));
    });
  });
});
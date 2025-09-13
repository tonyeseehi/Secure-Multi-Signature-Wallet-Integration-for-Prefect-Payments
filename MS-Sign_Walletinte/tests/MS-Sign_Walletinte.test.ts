import { describe, it, expect, beforeEach } from 'vitest';

// Mock Clarity contract interface
interface ContractResponse<T> {
  value: T;
  isOk: boolean;
}

interface WalletInfo {
  name: string;
  threshold: number;
  balance: number;
  currentNonce: number;
}

interface TransactionDetails {
  recipient: string;
  amount: number;
  memo: string;
  createdAt: number;
  expiresAt: number;
  executed: boolean;
  signaturesCount: number;
  createdBy: string;
}

// Mock contract class to simulate Clarity contract behavior
class MultiSigWallet {
  private signers = new Set<string>();
  private threshold = 2;
  private balance = 0;
  private nonce = 0;
  private transactions = new Map<number, TransactionDetails>();
  private signatures = new Map<string, Set<string>>();
  private initialized = false;

  initializeWallet(name: string, threshold: number, initialSigners: string[]): ContractResponse<boolean> {
    if (this.initialized) return { value: false, isOk: false };
    if (threshold < 1 || threshold > initialSigners.length) return { value: false, isOk: false };
    
    this.threshold = threshold;
    initialSigners.forEach(signer => this.signers.add(signer));
    this.initialized = true;
    
    return { value: true, isOk: true };
  }

  isAuthorizedSigner(signer: string): boolean {
    return this.signers.has(signer);
  }

  deposit(amount: number): ContractResponse<number> {
    if (amount <= 0) return { value: 0, isOk: false };
    this.balance += amount;
    return { value: amount, isOk: true };
  }

  createTransaction(sender: string, recipient: string, amount: number, memo: string): ContractResponse<number> {
    if (!this.signers.has(sender)) return { value: 0, isOk: false };
    if (amount <= 0 || amount > this.balance) return { value: 0, isOk: false };

    const txId = this.nonce++;
    const currentTime = Date.now();
    
    this.transactions.set(txId, {
      recipient,
      amount,
      memo,
      createdAt: currentTime,
      expiresAt: currentTime + 86400000, // 24 hours
      executed: false,
      signaturesCount: 0,
      createdBy: sender
    });

    this.signatures.set(txId.toString(), new Set());
    return { value: txId, isOk: true };
  }

  signTransaction(signer: string, txId: number): ContractResponse<boolean> {
    if (!this.signers.has(signer)) return { value: false, isOk: false };
    
    const tx = this.transactions.get(txId);
    if (!tx) return { value: false, isOk: false };
    if (tx.executed) return { value: false, isOk: false };
    if (Date.now() > tx.expiresAt) return { value: false, isOk: false };

    const txSignatures = this.signatures.get(txId.toString())!;
    if (txSignatures.has(signer)) return { value: false, isOk: false };

    txSignatures.add(signer);
    tx.signaturesCount = txSignatures.size;
    this.transactions.set(txId, tx);

    return { value: true, isOk: true };
  }

  executeTransaction(executor: string, txId: number): ContractResponse<boolean> {
    if (!this.signers.has(executor)) return { value: false, isOk: false };
    
    const tx = this.transactions.get(txId);
    if (!tx) return { value: false, isOk: false };
    if (tx.executed) return { value: false, isOk: false };
    if (Date.now() > tx.expiresAt) return { value: false, isOk: false };
    if (tx.signaturesCount < this.threshold) return { value: false, isOk: false };

    tx.executed = true;
    this.balance -= tx.amount;
    this.transactions.set(txId, tx);

    return { value: true, isOk: true };
  }

  getWalletInfo(): WalletInfo {
    return {
      name: "Prefect-MultiSig-Wallet",
      threshold: this.threshold,
      balance: this.balance,
      currentNonce: this.nonce
    };
  }

  getTransactionDetails(txId: number): TransactionDetails | null {
    return this.transactions.get(txId) || null;
  }

  getSignatureCount(txId: number): number {
    return this.signatures.get(txId.toString())?.size || 0;
  }

  addSigner(requester: string, newSigner: string): ContractResponse<boolean> {
    if (!this.signers.has(requester)) return { value: false, isOk: false };
    if (this.signers.has(newSigner)) return { value: false, isOk: false };
    
    this.signers.add(newSigner);
    return { value: true, isOk: true };
  }

  getBalance(): number {
    return this.balance;
  }
}

// Test Suite
describe('Multi-Signature Wallet Contract', () => {
  let wallet: MultiSigWallet;
  const signers = ['signer1', 'signer2', 'signer3'];

  beforeEach(() => {
    wallet = new MultiSigWallet();
  });

  describe('Wallet Initialization', () => {
    it('should initialize wallet with valid parameters', () => {
      const result = wallet.initializeWallet('TestWallet', 2, signers);
      expect(result.isOk).toBe(true);
      expect(wallet.isAuthorizedSigner('signer1')).toBe(true);
      expect(wallet.isAuthorizedSigner('signer2')).toBe(true);
    });

    it('should reject invalid threshold', () => {
      const result = wallet.initializeWallet('TestWallet', 5, signers);
      expect(result.isOk).toBe(false);
    });
  });

  describe('Deposit Functionality', () => {
    beforeEach(() => {
      wallet.initializeWallet('TestWallet', 2, signers);
    });

    it('should accept valid deposits', () => {
      const result = wallet.deposit(1000);
      expect(result.isOk).toBe(true);
      expect(wallet.getBalance()).toBe(1000);
    });

    it('should reject zero or negative deposits', () => {
      const result = wallet.deposit(0);
      expect(result.isOk).toBe(false);
    });
  });

  describe('Transaction Management', () => {
    beforeEach(() => {
      wallet.initializeWallet('TestWallet', 2, signers);
      wallet.deposit(1000);
    });

    it('should create transaction successfully', () => {
      const result = wallet.createTransaction('signer1', 'recipient1', 500, 'Payment memo');
      expect(result.isOk).toBe(true);
      expect(result.value).toBe(0); // First transaction ID
    });

    it('should reject transaction from unauthorized signer', () => {
      const result = wallet.createTransaction('unauthorized', 'recipient1', 500, 'memo');
      expect(result.isOk).toBe(false);
    });

    it('should reject transaction exceeding balance', () => {
      const result = wallet.createTransaction('signer1', 'recipient1', 2000, 'memo');
      expect(result.isOk).toBe(false);
    });
  });

  describe('Transaction Signing', () => {
    let txId: number;

    beforeEach(() => {
      wallet.initializeWallet('TestWallet', 2, signers);
      wallet.deposit(1000);
      const result = wallet.createTransaction('signer1', 'recipient1', 500, 'Payment memo');
      txId = result.value;
    });

    it('should allow authorized signers to sign', () => {
      const result = wallet.signTransaction('signer1', txId);
      expect(result.isOk).toBe(true);
      expect(wallet.getSignatureCount(txId)).toBe(1);
    });

    it('should prevent duplicate signatures', () => {
      wallet.signTransaction('signer1', txId);
      const result = wallet.signTransaction('signer1', txId);
      expect(result.isOk).toBe(false);
    });

    it('should reject signature from unauthorized signer', () => {
      const result = wallet.signTransaction('unauthorized', txId);
      expect(result.isOk).toBe(false);
    });
  });

  describe('Transaction Execution', () => {
    let txId: number;

    beforeEach(() => {
      wallet.initializeWallet('TestWallet', 2, signers);
      wallet.deposit(1000);
      const result = wallet.createTransaction('signer1', 'recipient1', 500, 'Payment memo');
      txId = result.value;
    });

    it('should execute transaction with sufficient signatures', () => {
      wallet.signTransaction('signer1', txId);
      wallet.signTransaction('signer2', txId);
      
      const result = wallet.executeTransaction('signer3', txId);
      expect(result.isOk).toBe(true);
      expect(wallet.getBalance()).toBe(500);
      
      const txDetails = wallet.getTransactionDetails(txId);
      expect(txDetails?.executed).toBe(true);
    });

    it('should reject execution with insufficient signatures', () => {
      wallet.signTransaction('signer1', txId);
      
      const result = wallet.executeTransaction('signer2', txId);
      expect(result.isOk).toBe(false);
    });

    it('should prevent double execution', () => {
      wallet.signTransaction('signer1', txId);
      wallet.signTransaction('signer2', txId);
      
      wallet.executeTransaction('signer1', txId);
      const result = wallet.executeTransaction('signer2', txId);
      expect(result.isOk).toBe(false);
    });
  });

  describe('Signer Management', () => {
    beforeEach(() => {
      wallet.initializeWallet('TestWallet', 2, signers);
    });

    it('should add new signer successfully', () => {
      const result = wallet.addSigner('signer1', 'newSigner');
      expect(result.isOk).toBe(true);
      expect(wallet.isAuthorizedSigner('newSigner')).toBe(true);
    });

    it('should prevent duplicate signer addition', () => {
      const result = wallet.addSigner('signer1', 'signer2');
      expect(result.isOk).toBe(false);
    });

    it('should reject unauthorized signer addition', () => {
      const result = wallet.addSigner('unauthorized', 'newSigner');
      expect(result.isOk).toBe(false);
    });
  });

  describe('Wallet Information', () => {
    it('should return correct wallet info', () => {
      wallet.initializeWallet('TestWallet', 2, signers);
      wallet.deposit(500);
      
      const info = wallet.getWalletInfo();
      expect(info.threshold).toBe(2);
      expect(info.balance).toBe(500);
      expect(info.currentNonce).toBe(0);
    });
  });
});
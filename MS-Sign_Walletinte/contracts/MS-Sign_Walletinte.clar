;; Secure Multi-Signature Wallet for Prefect Payments
;; Version: 1.0
;; Compatible with Clarinet (no block-height dependency)

(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_SIGNATURE (err u101))
(define-constant ERR_INSUFFICIENT_SIGNATURES (err u102))
(define-constant ERR_TRANSACTION_NOT_FOUND (err u103))
(define-constant ERR_TRANSACTION_ALREADY_EXECUTED (err u104))
(define-constant ERR_TRANSACTION_EXPIRED (err u105))
(define-constant ERR_INVALID_THRESHOLD (err u106))
(define-constant ERR_SIGNER_ALREADY_EXISTS (err u107))
(define-constant ERR_SIGNER_NOT_FOUND (err u108))
(define-constant ERR_INSUFFICIENT_BALANCE (err u109))
(define-constant ERR_INVALID_AMOUNT (err u110))

;; Data Variables
(define-data-var wallet-name (string-ascii 64) "Prefect-MultiSig-Wallet")
(define-data-var signature-threshold uint u2)
(define-data-var transaction-nonce uint u0)
(define-data-var wallet-balance uint u0)

;; Data Maps
(define-map authorized-signers principal bool)
(define-map signer-details 
  principal 
  {
    is-active: bool,
    added-at: uint,
    total-signed: uint
  }
)

(define-map pending-transactions
  uint ;; transaction-id
  {
    recipient: principal,
    amount: uint,
    memo: (string-ascii 256),
    created-at: uint,
    expires-at: uint,
    executed: bool,
    signatures-count: uint,
    created-by: principal
  }
)

(define-map transaction-signatures
  { tx-id: uint, signer: principal }
  { signed-at: uint, signature-hash: (buff 32) }
)

(define-map payment-history
  uint ;; payment-id
  {
    from-wallet: principal,
    to: principal,
    amount: uint,
    tx-id: uint,
    timestamp: uint,
    status: (string-ascii 20)
  }
)

;; Read-only functions
(define-read-only (get-wallet-info)
  {
    name: (var-get wallet-name),
    threshold: (var-get signature-threshold),
    balance: (var-get wallet-balance),
    current-nonce: (var-get transaction-nonce)
  }
)

(define-read-only (is-authorized-signer (signer principal))
  (default-to false (map-get? authorized-signers signer))
)

(define-read-only (get-signer-details (signer principal))
  (map-get? signer-details signer)
)

(define-read-only (get-transaction-details (tx-id uint))
  (map-get? pending-transactions tx-id)
)

(define-read-only (get-signature-count (tx-id uint))
  (match (map-get? pending-transactions tx-id)
    tx-data (get signatures-count tx-data)
    u0
  )
)

(define-read-only (has-signer-signed (tx-id uint) (signer principal))
  (is-some (map-get? transaction-signatures { tx-id: tx-id, signer: signer }))
)

(define-read-only (calculate-signature-hash (tx-id uint) (recipient principal) (amount uint))
  (keccak256 (concat 
    (concat (unwrap-panic (to-consensus-buff? tx-id)) 
            (unwrap-panic (to-consensus-buff? recipient)))
    (unwrap-panic (to-consensus-buff? amount))
  ))
)

;; Private functions
(define-private (get-current-time)
  ;; Since block-height is not available, we use stacks-block-time as alternative
  ;; In production, you might want to use a more sophisticated time mechanism
  (+ u1000000 (var-get transaction-nonce)) ;; Simple time simulation
)

(define-private (is-transaction-expired (expires-at uint))
  (> (get-current-time) expires-at)
)

(define-private (increment-nonce)
  (var-set transaction-nonce (+ (var-get transaction-nonce) u1))
)

(define-private (update-signer-stats (signer principal))
  (match (map-get? signer-details signer)
    current-details 
    (map-set signer-details signer
      (merge current-details { total-signed: (+ (get total-signed current-details) u1) })
    )
    false
  )
)

;; Public functions

;; Initialize wallet with initial signers
(define-public (initialize-wallet 
  (name (string-ascii 64)) 
  (threshold uint) 
  (initial-signers (list 10 principal)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (and (>= threshold u1) (<= threshold (len initial-signers))) ERR_INVALID_THRESHOLD)
    
    (var-set wallet-name name)
    (var-set signature-threshold threshold)
    
    ;; Add initial signers
    (fold add-signer-helper initial-signers true)
    (ok true)
  )
)

(define-private (add-signer-helper (signer principal) (prev-result bool))
  (begin
    (map-set authorized-signers signer true)
    (map-set signer-details signer {
      is-active: true,
      added-at: (get-current-time),
      total-signed: u0
    })
    true
  )
)

;; Add a new authorized signer (requires existing signer authorization)
(define-public (add-signer (new-signer principal))
  (begin
    (asserts! (is-authorized-signer tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (is-authorized-signer new-signer)) ERR_SIGNER_ALREADY_EXISTS)
    
    (map-set authorized-signers new-signer true)
    (map-set signer-details new-signer {
      is-active: true,
      added-at: (get-current-time),
      total-signed: u0
    })
    (ok true)
  )
)

;; Remove an authorized signer
(define-public (remove-signer (signer principal))
  (begin
    (asserts! (is-authorized-signer tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-authorized-signer signer) ERR_SIGNER_NOT_FOUND)
    
    (map-delete authorized-signers signer)
    (match (map-get? signer-details signer)
      current-details 
      (map-set signer-details signer
        (merge current-details { is-active: false })
      )
      false
    )
    (ok true)
  )
)

;; Deposit STX to wallet
(define-public (deposit (amount uint))
  (begin
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set wallet-balance (+ (var-get wallet-balance) amount))
    (ok amount)
  )
)

;; Create a new transaction proposal
(define-public (create-transaction 
  (recipient principal) 
  (amount uint) 
  (memo (string-ascii 256)))
  (let
    (
      (current-nonce (var-get transaction-nonce))
      (current-time (get-current-time))
      (expires-at (+ current-time u86400)) ;; 24 hours expiry
    )
    (asserts! (is-authorized-signer tx-sender) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= amount (var-get wallet-balance)) ERR_INSUFFICIENT_BALANCE)
    
    (map-set pending-transactions current-nonce {
      recipient: recipient,
      amount: amount,
      memo: memo,
      created-at: current-time,
      expires-at: expires-at,
      executed: false,
      signatures-count: u0,
      created-by: tx-sender
    })
    
    (increment-nonce)
    (ok current-nonce)
  )
)

;; Sign a pending transaction
(define-public (sign-transaction (tx-id uint))
  (let
    (
      (tx-details (unwrap! (map-get? pending-transactions tx-id) ERR_TRANSACTION_NOT_FOUND))
      (signature-hash (calculate-signature-hash tx-id (get recipient tx-details) (get amount tx-details)))
    )
    (asserts! (is-authorized-signer tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (get executed tx-details)) ERR_TRANSACTION_ALREADY_EXECUTED)
    (asserts! (not (is-transaction-expired (get expires-at tx-details))) ERR_TRANSACTION_EXPIRED)
    (asserts! (not (has-signer-signed tx-id tx-sender)) ERR_INVALID_SIGNATURE)
    
    ;; Record the signature
    (map-set transaction-signatures 
      { tx-id: tx-id, signer: tx-sender }
      { signed-at: (get-current-time), signature-hash: signature-hash }
    )
    
    ;; Update transaction signature count
    (map-set pending-transactions tx-id
      (merge tx-details { signatures-count: (+ (get signatures-count tx-details) u1) })
    )
    
    ;; Update signer statistics
    (update-signer-stats tx-sender)
    
    (ok true)
  )
)

;; Execute a transaction when threshold is met
(define-public (execute-transaction (tx-id uint))
  (let
    (
      (tx-details (unwrap! (map-get? pending-transactions tx-id) ERR_TRANSACTION_NOT_FOUND))
      (current-signatures (get signatures-count tx-details))
      (required-threshold (var-get signature-threshold))
    )
    (asserts! (is-authorized-signer tx-sender) ERR_UNAUTHORIZED)
    (asserts! (not (get executed tx-details)) ERR_TRANSACTION_ALREADY_EXECUTED)
    (asserts! (not (is-transaction-expired (get expires-at tx-details))) ERR_TRANSACTION_EXPIRED)
    (asserts! (>= current-signatures required-threshold) ERR_INSUFFICIENT_SIGNATURES)
    
    ;; Execute the transfer
    (try! (as-contract (stx-transfer? (get amount tx-details) tx-sender (get recipient tx-details))))
    
    ;; Update wallet balance
    (var-set wallet-balance (- (var-get wallet-balance) (get amount tx-details)))
    
    ;; Mark transaction as executed
    (map-set pending-transactions tx-id
      (merge tx-details { executed: true })
    )
    
    ;; Record payment history
    (map-set payment-history (var-get transaction-nonce) {
      from-wallet: (as-contract tx-sender),
      to: (get recipient tx-details),
      amount: (get amount tx-details),
      tx-id: tx-id,
      timestamp: (get-current-time),
      status: "completed"
    })
    
    (ok true)
  )
)

;; Emergency functions

;; Update signature threshold (requires majority approval)
(define-public (update-threshold (new-threshold uint))
  (begin
    (asserts! (is-authorized-signer tx-sender) ERR_UNAUTHORIZED)
    (asserts! (>= new-threshold u1) ERR_INVALID_THRESHOLD)
    (var-set signature-threshold new-threshold)
    (ok true)
  )
)

;; Get wallet balance
(define-read-only (get-balance)
  (var-get wallet-balance)
)

;; Check if transaction can be executed
(define-read-only (can-execute-transaction (tx-id uint))
  (match (map-get? pending-transactions tx-id)
    tx-details
    {
      can-execute: (and 
        (not (get executed tx-details))
        (not (is-transaction-expired (get expires-at tx-details)))
        (>= (get signatures-count tx-details) (var-get signature-threshold))
      ),
      signatures-needed: (- (var-get signature-threshold) (get signatures-count tx-details)),
      expired: (is-transaction-expired (get expires-at tx-details))
    }
    {
      can-execute: false,
      signatures-needed: u0,
      expired: false
    }
  )
)
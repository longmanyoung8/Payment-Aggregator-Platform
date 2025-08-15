;; Payment Aggregator Platform Smart Contract
;; A comprehensive payment processing system with multiple provider support

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_AMOUNT (err u101))
(define-constant ERR_INSUFFICIENT_BALANCE (err u102))
(define-constant ERR_PROVIDER_NOT_FOUND (err u103))
(define-constant ERR_PROVIDER_DISABLED (err u104))
(define-constant ERR_PAYMENT_FAILED (err u105))
(define-constant ERR_INVALID_MERCHANT (err u106))
(define-constant ERR_PAYMENT_NOT_FOUND (err u107))
(define-constant ERR_ALREADY_PROCESSED (err u108))

;; Data Variables
(define-data-var next-payment-id uint u1)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% = 250 basis points
(define-data-var emergency-pause bool false)

;; Data Maps

;; Payment Providers Configuration
(define-map payment-providers
  { provider-id: uint }
  {
    name: (string-ascii 50),
    enabled: bool,
    fee-percentage: uint, ;; in basis points (100 = 1%)
    priority: uint, ;; lower number = higher priority
    max-amount: uint,
    min-amount: uint
  }
)

;; Merchant Configuration
(define-map merchants
  { merchant-address: principal }
  {
    merchant-name: (string-ascii 100),
    active: bool,
    total-volume: uint,
    total-transactions: uint,
    preferred-provider: (optional uint)
  }
)

;; Payment Records
(define-map payments
  { payment-id: uint }
  {
    merchant: principal,
    customer: principal,
    amount: uint,
    currency: (string-ascii 10),
    provider-id: uint,
    status: (string-ascii 20), ;; "pending", "completed", "failed", "refunded"
    timestamp: uint,
    fee-amount: uint,
    reference: (string-ascii 100)
  }
)

;; Transaction History for easy querying
(define-map merchant-payments
  { merchant: principal, payment-id: uint }
  { exists: bool }
)

;; Customer Payment History
(define-map customer-payments
  { customer: principal, payment-id: uint }
  { exists: bool }
)

;; Provider Statistics
(define-map provider-stats
  { provider-id: uint }
  {
    total-volume: uint,
    total-transactions: uint,
    success-rate: uint, ;; in basis points
    last-used: uint
  }
)

;; Merchant Balances (for escrow/settlement)
(define-map merchant-balances
  { merchant: principal }
  { balance: uint }
)

;; Read-only functions

;; Get payment provider details
(define-read-only (get-payment-provider (provider-id uint))
  (map-get? payment-providers { provider-id: provider-id })
)

;; Get merchant information
(define-read-only (get-merchant-info (merchant-address principal))
  (map-get? merchants { merchant-address: merchant-address })
)

;; Get payment details
(define-read-only (get-payment (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

;; Get merchant balance
(define-read-only (get-merchant-balance (merchant principal))
  (default-to u0 (get balance (map-get? merchant-balances { merchant: merchant })))
)

;; Get provider statistics
(define-read-only (get-provider-stats (provider-id uint))
  (map-get? provider-stats { provider-id: provider-id })
)

;; Get platform fee percentage
(define-read-only (get-platform-fee)
  (var-get platform-fee-percentage)
)

;; Check if system is paused
(define-read-only (is-system-paused)
  (var-get emergency-pause)
)

;; Get next payment ID
(define-read-only (get-next-payment-id)
  (var-get next-payment-id)
)

;; Get optimal provider for amount (lowest fee + priority)
(define-read-only (get-optimal-provider (amount uint))
  (let (
    (provider-1 (map-get? payment-providers { provider-id: u1 }))
    (provider-2 (map-get? payment-providers { provider-id: u2 }))
    (provider-3 (map-get? payment-providers { provider-id: u3 }))
  )
    (if (and (is-some provider-1) 
             (get enabled (unwrap-panic provider-1))
             (>= amount (get min-amount (unwrap-panic provider-1)))
             (<= amount (get max-amount (unwrap-panic provider-1))))
      (some u1)
      (if (and (is-some provider-2) 
               (get enabled (unwrap-panic provider-2))
               (>= amount (get min-amount (unwrap-panic provider-2)))
               (<= amount (get max-amount (unwrap-panic provider-2))))
        (some u2)
        (if (and (is-some provider-3) 
                 (get enabled (unwrap-panic provider-3))
                 (>= amount (get min-amount (unwrap-panic provider-3)))
                 (<= amount (get max-amount (unwrap-panic provider-3))))
          (some u3)
          none
        )
      )
    )
  )
)

;; Public functions

;; Initialize contract with default providers
(define-public (initialize-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    ;; Add default payment providers
    (map-set payment-providers
      { provider-id: u1 }
      {
        name: "StripeProvider",
        enabled: true,
        fee-percentage: u290, ;; 2.9%
        priority: u1,
        max-amount: u1000000, ;; $10,000 in cents
        min-amount: u100 ;; $1 in cents
      }
    )
    
    (map-set payment-providers
      { provider-id: u2 }
      {
        name: "PayPalProvider",
        enabled: true,
        fee-percentage: u349, ;; 3.49%
        priority: u2,
        max-amount: u500000, ;; $5,000 in cents
        min-amount: u50 ;; $0.50 in cents
      }
    )
    
    (map-set payment-providers
      { provider-id: u3 }
      {
        name: "SquareProvider",
        enabled: true,
        fee-percentage: u275, ;; 2.75%
        priority: u3,
        max-amount: u2000000, ;; $20,000 in cents
        min-amount: u100 ;; $1 in cents
      }
    )
    
    ;; Initialize provider stats
    (map-set provider-stats { provider-id: u1 } 
      { total-volume: u0, total-transactions: u0, success-rate: u10000, last-used: u0 })
    (map-set provider-stats { provider-id: u2 } 
      { total-volume: u0, total-transactions: u0, success-rate: u10000, last-used: u0 })
    (map-set provider-stats { provider-id: u3 } 
      { total-volume: u0, total-transactions: u0, success-rate: u10000, last-used: u0 })
    
    (ok true)
  )
)

;; Register a new merchant
(define-public (register-merchant (merchant-name (string-ascii 100)))
  (begin
    (asserts! (not (var-get emergency-pause)) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? merchants { merchant-address: tx-sender })) ERR_UNAUTHORIZED)
    
    (map-set merchants
      { merchant-address: tx-sender }
      {
        merchant-name: merchant-name,
        active: true,
        total-volume: u0,
        total-transactions: u0,
        preferred-provider: none
      }
    )
    
    (map-set merchant-balances
      { merchant: tx-sender }
      { balance: u0 }
    )
    
    (ok true)
  )
)

;; Process payment with automatic provider selection
(define-public (process-payment 
  (customer principal)
  (amount uint)
  (currency (string-ascii 10))
  (reference (string-ascii 100))
  (preferred-provider (optional uint)))
  (let (
    (payment-id (var-get next-payment-id))
    (merchant-info (unwrap! (map-get? merchants { merchant-address: tx-sender }) ERR_INVALID_MERCHANT))
    (selected-provider (if (is-some preferred-provider)
                        preferred-provider
                        (get-optimal-provider amount)))
    (provider-info (unwrap! (if (is-some selected-provider)
                                (map-get? payment-providers { provider-id: (unwrap-panic selected-provider) })
                                none) ERR_PROVIDER_NOT_FOUND))
    (platform-fee (/ (* amount (var-get platform-fee-percentage)) u10000))
    (provider-fee (/ (* amount (get fee-percentage provider-info)) u10000))
    (total-fees (+ platform-fee provider-fee))
  )
    (asserts! (not (var-get emergency-pause)) ERR_UNAUTHORIZED)
    (asserts! (get active merchant-info) ERR_INVALID_MERCHANT)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (get enabled provider-info) ERR_PROVIDER_DISABLED)
    (asserts! (>= amount (get min-amount provider-info)) ERR_INVALID_AMOUNT)
    (asserts! (<= amount (get max-amount provider-info)) ERR_INVALID_AMOUNT)
    
    ;; Create payment record
    (map-set payments
      { payment-id: payment-id }
      {
        merchant: tx-sender,
        customer: customer,
        amount: amount,
        currency: currency,
        provider-id: (unwrap-panic selected-provider),
        status: "completed", ;; Simplified - in reality would be "pending" first
        timestamp: (+ u1000000 payment-id),
        fee-amount: total-fees,
        reference: reference
      }
    )
    
    ;; Add to merchant and customer payment history
    (map-set merchant-payments
      { merchant: tx-sender, payment-id: payment-id }
      { exists: true }
    )
    
    (map-set customer-payments
      { customer: customer, payment-id: payment-id }
      { exists: true }
    )
    
    ;; Update merchant stats
    (map-set merchants
      { merchant-address: tx-sender }
      (merge merchant-info {
        total-volume: (+ (get total-volume merchant-info) amount),
        total-transactions: (+ (get total-transactions merchant-info) u1)
      })
    )
    
    ;; Update provider stats
    (let (
      (current-stats (default-to 
        { total-volume: u0, total-transactions: u0, success-rate: u10000, last-used: u0 }
        (map-get? provider-stats { provider-id: (unwrap-panic selected-provider) })))
    )
      (map-set provider-stats
        { provider-id: (unwrap-panic selected-provider) }
        {
          total-volume: (+ (get total-volume current-stats) amount),
          total-transactions: (+ (get total-transactions current-stats) u1),
          success-rate: (get success-rate current-stats), ;; Would calculate based on success/failure
          last-used: (+ u2000000 (unwrap-panic selected-provider))
        }
      )
    )
    
    ;; Update merchant balance (amount minus fees)
    (let (
      (net-amount (- amount total-fees))
      (current-balance (get-merchant-balance tx-sender))
    )
      (map-set merchant-balances
        { merchant: tx-sender }
        { balance: (+ current-balance net-amount) }
      )
    )
    
    ;; Increment payment ID for next transaction
    (var-set next-payment-id (+ payment-id u1))
    
    (ok payment-id)
  )
)

;; Refund a payment
(define-public (refund-payment (payment-id uint))
  (let (
    (payment-info (unwrap! (map-get? payments { payment-id: payment-id }) ERR_PAYMENT_NOT_FOUND))
  )
    (asserts! (not (var-get emergency-pause)) ERR_UNAUTHORIZED)
    (asserts! (is-eq tx-sender (get merchant payment-info)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status payment-info) "completed") ERR_ALREADY_PROCESSED)
    
    ;; Update payment status
    (map-set payments
      { payment-id: payment-id }
      (merge payment-info { status: "refunded" })
    )
    
    ;; Update merchant balance
    (let (
      (refund-amount (- (get amount payment-info) (get fee-amount payment-info)))
      (current-balance (get-merchant-balance tx-sender))
    )
      (asserts! (>= current-balance refund-amount) ERR_INSUFFICIENT_BALANCE)
      (map-set merchant-balances
        { merchant: tx-sender }
        { balance: (- current-balance refund-amount) }
      )
    )
    
    (ok true)
  )
)

;; Withdraw merchant balance
(define-public (withdraw-balance (amount uint))
  (let (
    (current-balance (get-merchant-balance tx-sender))
    (merchant-info (unwrap! (map-get? merchants { merchant-address: tx-sender }) ERR_INVALID_MERCHANT))
  )
    (asserts! (not (var-get emergency-pause)) ERR_UNAUTHORIZED)
    (asserts! (get active merchant-info) ERR_INVALID_MERCHANT)
    (asserts! (>= current-balance amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Update balance
    (map-set merchant-balances
      { merchant: tx-sender }
      { balance: (- current-balance amount) }
    )
    
    ;; In a real implementation, this would trigger an actual withdrawal
    ;; For now, we just update the balance
    
    (ok amount)
  )
)

;; Admin functions

;; Update payment provider
(define-public (update-provider 
  (provider-id uint)
  (name (string-ascii 50))
  (enabled bool)
  (fee-percentage uint)
  (priority uint)
  (max-amount uint)
  (min-amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set payment-providers
      { provider-id: provider-id }
      {
        name: name,
        enabled: enabled,
        fee-percentage: fee-percentage,
        priority: priority,
        max-amount: max-amount,
        min-amount: min-amount
      }
    )
    
    (ok true)
  )
)

;; Update platform fee
(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= new-fee u1000) ERR_INVALID_AMOUNT) ;; Max 10%
    
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; Emergency pause/unpause
(define-public (toggle-emergency-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (var-set emergency-pause (not (var-get emergency-pause)))
    (ok (var-get emergency-pause))
  )
)

;; Disable merchant
(define-public (disable-merchant (merchant-address principal))
  (let (
    (merchant-info (unwrap! (map-get? merchants { merchant-address: merchant-address }) ERR_INVALID_MERCHANT))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set merchants
      { merchant-address: merchant-address }
      (merge merchant-info { active: false })
    )
    
    (ok true)
  )
)
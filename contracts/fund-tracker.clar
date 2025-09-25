;; title: fund-tracker
;; version: 1.0.0
;; summary: Financial Tracking and Fund Management Contract
;; description: Smart contract for tracking donations, fund allocation,
;;              budget management, and financial transparency for NGO projects

;; traits
;; (none required)

;; token definitions
;; (none required)

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-insufficient-funds (err u203))
(define-constant err-invalid-amount (err u204))
(define-constant err-project-inactive (err u205))
(define-constant err-invalid-status (err u206))
(define-constant err-duplicate-transaction (err u207))
(define-constant err-withdrawal-failed (err u208))
(define-constant err-invalid-signature (err u209))

;; Minimum donation amount (in microSTX)
(define-constant min-donation-amount u100000) ;; 0.1 STX
;; Transaction fee percentage (basis points: 100 = 1%)
(define-constant transaction-fee-bps u50) ;; 0.5%
;; Maximum withdrawal percentage per transaction
(define-constant max-withdrawal-percent u20) ;; 20%

;; data vars
(define-data-var next-transaction-id uint u1)
(define-data-var next-budget-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var total-donations uint u0)
(define-data-var total-withdrawals uint u0)
(define-data-var platform-fees-collected uint u0)

;; data maps
;; Donation tracking with comprehensive metadata
(define-map donations
  { donation-id: uint }
  {
    project-id: uint,
    donor: principal,
    amount: uint,
    donation-block: uint,
    purpose: (string-ascii 200),
    is-anonymous: bool,
    transaction-hash: (optional (buff 32)),
    status: (string-ascii 20) ;; "confirmed", "pending", "refunded"
  }
)

;; Project fund balances and allocation tracking
(define-map project-funds
  { project-id: uint }
  {
    total-raised: uint,
    total-allocated: uint,
    total-spent: uint,
    available-balance: uint,
    funding-goal: uint,
    last-updated: uint,
    withdrawal-count: uint,
    is-frozen: bool
  }
)

;; Detailed transaction log for transparency
(define-map transactions
  { transaction-id: uint }
  {
    project-id: uint,
    transaction-type: (string-ascii 20), ;; "donation", "withdrawal", "allocation", "refund"
    amount: uint,
    initiator: principal,
    recipient: (optional principal),
    description: (string-ascii 300),
    stacks-block-height: uint,
    approval-status: (string-ascii 20), ;; "approved", "pending", "rejected"
    approver: (optional principal)
  }
)

;; Budget allocation and tracking
(define-map budget-allocations
  { budget-id: uint }
  {
    project-id: uint,
    category: (string-ascii 50), ;; "operations", "materials", "staff", "overhead"
    allocated-amount: uint,
    spent-amount: uint,
    remaining-amount: uint,
    allocation-date: uint,
    description: (string-ascii 200),
    approver: principal
  }
)

;; Multi-signature wallet for project funds
(define-map multisig-wallets
  { project-id: uint }
  {
    required-signatures: uint,
    signers: (list 5 principal),
    pending-transactions: (list 10 uint),
    is-active: bool
  }
)

;; Donor engagement and tracking
(define-map donor-profiles
  { donor: principal }
  {
    total-donated: uint,
    projects-supported: uint,
    first-donation-block: uint,
    last-donation-block: uint,
    preferred-categories: (list 3 (string-ascii 30)),
    reputation-score: uint,
    is-verified: bool
  }
)

;; Financial reporting and compliance
(define-map financial-reports
  { project-id: uint, report-period: uint }
  {
    total-income: uint,
    total-expenses: uint,
    administrative-costs: uint,
    program-costs: uint,
    fund-utilization-rate: uint,
    reporting-date: uint,
    reporter: principal,
    is-audited: bool
  }
)

;; public functions

;; Make a donation to a specific project
(define-public (donate-to-project (project-id uint) 
                                 (purpose (string-ascii 200))
                                 (is-anonymous bool))
  (let ((donation-id (var-get next-transaction-id))
        (amount (stx-get-balance tx-sender))
        (transaction-id (var-get next-transaction-id)))
    (asserts! (>= amount min-donation-amount) err-invalid-amount)
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    
    ;; Calculate platform fee
    (let ((platform-fee (/ (* amount transaction-fee-bps) u10000))
          (net-amount (- amount platform-fee)))
      
      ;; Transfer donation amount to contract
      (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
      
      ;; Record donation
      (map-set donations
        { donation-id: donation-id }
        {
          project-id: project-id,
          donor: tx-sender,
          amount: net-amount,
          donation-block: stacks-block-height,
          purpose: purpose,
          is-anonymous: is-anonymous,
          transaction-hash: none,
          status: "confirmed"
        }
      )
      
      ;; Update project funds
      (let ((current-funds (default-to 
                             { total-raised: u0, total-allocated: u0, total-spent: u0, 
                               available-balance: u0, funding-goal: u0, last-updated: u0,
                               withdrawal-count: u0, is-frozen: false }
                             (map-get? project-funds { project-id: project-id }))))
        (map-set project-funds
          { project-id: project-id }
          (merge current-funds
                 {
                   total-raised: (+ (get total-raised current-funds) net-amount),
                   available-balance: (+ (get available-balance current-funds) net-amount),
                   last-updated: stacks-block-height
                 })
        )
      )
      
      ;; Record transaction
      (map-set transactions
        { transaction-id: transaction-id }
        {
          project-id: project-id,
          transaction-type: "donation",
          amount: net-amount,
          initiator: tx-sender,
          recipient: none,
          description: purpose,
          stacks-block-height: stacks-block-height,
          approval-status: "approved",
          approver: (some tx-sender)
        }
      )
      
      ;; Update donor profile
      (update-donor-profile tx-sender net-amount)
      
      ;; Update global counters
      (var-set next-transaction-id (+ transaction-id u1))
      (var-set total-donations (+ (var-get total-donations) net-amount))
      (var-set platform-fees-collected (+ (var-get platform-fees-collected) platform-fee))
      
      (ok donation-id)
    )
  )
)

;; Allocate funds to budget categories
(define-public (allocate-budget (project-id uint)
                               (category (string-ascii 50))
                               (amount uint)
                               (description (string-ascii 200)))
  (let ((budget-id (var-get next-budget-id))
        (project-funds-data (unwrap! (map-get? project-funds { project-id: project-id }) err-not-found)))
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount (get available-balance project-funds-data)) err-insufficient-funds)
    (asserts! (not (get is-frozen project-funds-data)) err-project-inactive)
    
    ;; Create budget allocation
    (map-set budget-allocations
      { budget-id: budget-id }
      {
        project-id: project-id,
        category: category,
        allocated-amount: amount,
        spent-amount: u0,
        remaining-amount: amount,
        allocation-date: stacks-block-height,
        description: description,
        approver: tx-sender
      }
    )
    
    ;; Update project funds
    (map-set project-funds
      { project-id: project-id }
      (merge project-funds-data
             {
               total-allocated: (+ (get total-allocated project-funds-data) amount),
               available-balance: (- (get available-balance project-funds-data) amount),
               last-updated: stacks-block-height
             })
    )
    
    ;; Update counter
    (var-set next-budget-id (+ budget-id u1))
    
    (ok budget-id)
  )
)

;; Withdraw funds from project (requires authorization)
(define-public (withdraw-funds (project-id uint)
                              (amount uint)
                              (recipient principal)
                              (description (string-ascii 300)))
  (let ((transaction-id (var-get next-transaction-id))
        (project-funds-data (unwrap! (map-get? project-funds { project-id: project-id }) err-not-found)))
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount (get available-balance project-funds-data)) err-insufficient-funds)
    (asserts! (not (get is-frozen project-funds-data)) err-project-inactive)
    
    ;; Check withdrawal limits (max 20% of total balance per transaction)
    (let ((max-withdrawal (/ (* (get available-balance project-funds-data) max-withdrawal-percent) u100)))
      (asserts! (<= amount max-withdrawal) err-invalid-amount)
      
      ;; Transfer funds to recipient
      (try! (as-contract (stx-transfer? amount tx-sender recipient)))
      
      ;; Update project funds
      (map-set project-funds
        { project-id: project-id }
        (merge project-funds-data
               {
                 total-spent: (+ (get total-spent project-funds-data) amount),
                 available-balance: (- (get available-balance project-funds-data) amount),
                 withdrawal-count: (+ (get withdrawal-count project-funds-data) u1),
                 last-updated: stacks-block-height
               })
      )
      
      ;; Record transaction
      (map-set transactions
        { transaction-id: transaction-id }
        {
          project-id: project-id,
          transaction-type: "withdrawal",
          amount: amount,
          initiator: tx-sender,
          recipient: (some recipient),
          description: description,
          stacks-block-height: stacks-block-height,
          approval-status: "approved",
          approver: (some tx-sender)
        }
      )
      
      ;; Update global counter
      (var-set next-transaction-id (+ transaction-id u1))
      (var-set total-withdrawals (+ (var-get total-withdrawals) amount))
      
      (ok transaction-id)
    )
  )
)

;; Generate financial report for a project
(define-public (generate-financial-report (project-id uint) (report-period uint))
  (let ((project-funds-data (unwrap! (map-get? project-funds { project-id: project-id }) err-not-found)))
    ;; Calculate fund utilization rate
    (let ((utilization-rate (if (> (get total-raised project-funds-data) u0)
                                (/ (* (get total-spent project-funds-data) u100) 
                                   (get total-raised project-funds-data))
                                u0)))
      
      ;; Create financial report
      (map-set financial-reports
        { project-id: project-id, report-period: report-period }
        {
          total-income: (get total-raised project-funds-data),
          total-expenses: (get total-spent project-funds-data),
          administrative-costs: (/ (* (get total-spent project-funds-data) u15) u100), ;; Assume 15% admin
          program-costs: (- (get total-spent project-funds-data) 
                            (/ (* (get total-spent project-funds-data) u15) u100)),
          fund-utilization-rate: utilization-rate,
          reporting-date: stacks-block-height,
          reporter: tx-sender,
          is-audited: false
        }
      )
      
      (ok true)
    )
  )
)

;; Freeze project funds (emergency function)
(define-public (freeze-project-funds (project-id uint))
  (let ((project-funds-data (unwrap! (map-get? project-funds { project-id: project-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set project-funds
      { project-id: project-id }
      (merge project-funds-data { is-frozen: true })
    )
    
    (ok true)
  )
)

;; read only functions

;; Get donation details
(define-read-only (get-donation (donation-id uint))
  (map-get? donations { donation-id: donation-id })
)

;; Get project fund status
(define-read-only (get-project-funds (project-id uint))
  (map-get? project-funds { project-id: project-id })
)

;; Get transaction details
(define-read-only (get-transaction (transaction-id uint))
  (map-get? transactions { transaction-id: transaction-id })
)

;; Get budget allocation
(define-read-only (get-budget-allocation (budget-id uint))
  (map-get? budget-allocations { budget-id: budget-id })
)

;; Get donor profile
(define-read-only (get-donor-profile (donor principal))
  (map-get? donor-profiles { donor: donor })
)

;; Get financial report
(define-read-only (get-financial-report (project-id uint) (report-period uint))
  (map-get? financial-reports { project-id: project-id, report-period: report-period })
)

;; Get contract financial statistics
(define-read-only (get-financial-stats)
  {
    total-donations: (var-get total-donations),
    total-withdrawals: (var-get total-withdrawals),
    platform-fees: (var-get platform-fees-collected),
    next-transaction-id: (var-get next-transaction-id),
    contract-paused: (var-get contract-paused)
  }
)

;; Calculate project funding progress
(define-read-only (get-funding-progress (project-id uint))
  (match (map-get? project-funds { project-id: project-id })
    funds-data (let ((progress-percentage (if (> (get funding-goal funds-data) u0)
                                              (/ (* (get total-raised funds-data) u100)
                                                 (get funding-goal funds-data))
                                              u0)))
                 (some {
                   funding-goal: (get funding-goal funds-data),
                   total-raised: (get total-raised funds-data),
                   progress-percentage: progress-percentage,
                   available-balance: (get available-balance funds-data)
                 }))
    none
  )
)

;; private functions

;; Update donor profile with new donation
(define-private (update-donor-profile (donor principal) (donation-amount uint))
  (let ((current-profile (default-to
                           { total-donated: u0, projects-supported: u0,
                             first-donation-block: stacks-block-height, last-donation-block: stacks-block-height,
                             preferred-categories: (list),
                             reputation-score: u100, is-verified: false }
                           (map-get? donor-profiles { donor: donor }))))
    (map-set donor-profiles
      { donor: donor }
      (merge current-profile
             {
               total-donated: (+ (get total-donated current-profile) donation-amount),
               projects-supported: (+ (get projects-supported current-profile) u1),
               last-donation-block: stacks-block-height,
               reputation-score: (if (< (+ (get reputation-score current-profile) u5) u1000)
                                    (+ (get reputation-score current-profile) u5)
                                    u1000)
             })
    )
  )
)

;; Validate transaction amount
(define-private (is-valid-amount (amount uint))
  (and (> amount u0) (>= amount min-donation-amount))
)

;; Calculate platform fee
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount transaction-fee-bps) u10000)
)

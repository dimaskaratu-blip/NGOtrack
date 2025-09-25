;; title: ngo-registry
;; version: 1.0.0
;; summary: NGO Registration and Project Management Contract
;; description: Smart contract for managing NGO profiles, project creation, 
;;              impact tracking, and stakeholder engagement on the blockchain

;; traits
;; (none required)

;; token definitions
;; (none required)

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-stake (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-input (err u106))
(define-constant err-project-not-active (err u107))
(define-constant err-insufficient-funds (err u108))

;; Minimum stake required to register an NGO (in microSTX)
(define-constant min-ngo-stake u50000000) ;; 50 STX
;; Minimum funding goal for projects (in microSTX)  
(define-constant min-project-funding u1000000) ;; 1 STX

;; data vars
(define-data-var next-ngo-id uint u1)
(define-data-var next-project-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var total-registered-ngos uint u0)
(define-data-var total-active-projects uint u0)

;; data maps
;; NGO registry with comprehensive profile data
(define-map ngos
  { ngo-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    owner: principal,
    registration-block: uint,
    stake-amount: uint,
    is-verified: bool,
    is-active: bool,
    total-projects: uint,
    total-funding-received: uint,
    reputation-score: uint
  }
)

;; Project registry with detailed tracking
(define-map projects
  { project-id: uint }
  {
    ngo-id: uint,
    name: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    funding-goal: uint,
    current-funding: uint,
    start-block: uint,
    end-block: uint,
    status: (string-ascii 20), ;; "active", "completed", "cancelled"
    impact-metrics: (string-ascii 200),
    beneficiaries-count: uint,
    is-public: bool
  }
)

;; Stakeholder registry for donors and beneficiaries
(define-map stakeholders
  { stakeholder: principal, project-id: uint }
  {
    role: (string-ascii 20), ;; "donor", "beneficiary", "volunteer"
    contribution-amount: uint,
    engagement-date: uint,
    feedback-score: uint,
    is-active: bool
  }
)

;; Impact metrics tracking
(define-map impact-reports
  { project-id: uint, report-id: uint }
  {
    reporter: principal,
    metrics: (string-ascii 300),
    verification-status: (string-ascii 20), ;; "pending", "verified", "rejected"
    submission-block: uint,
    verifier: (optional principal)
  }
)

;; NGO owner mapping for access control
(define-map ngo-owners
  { owner: principal }
  { ngo-id: uint }
)

;; public functions

;; Register a new NGO with stake requirement
(define-public (register-ngo (name (string-ascii 100)) 
                            (description (string-ascii 500))
                            (category (string-ascii 50)))
  (let ((ngo-id (var-get next-ngo-id))
        (stake-amount (stx-get-balance tx-sender)))
    (asserts! (>= stake-amount min-ngo-stake) err-insufficient-stake)
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> (len description) u0) err-invalid-input)
    (asserts! (is-none (map-get? ngo-owners { owner: tx-sender })) err-already-exists)
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? min-ngo-stake tx-sender (as-contract tx-sender)))
    
    ;; Create NGO record
    (map-set ngos
      { ngo-id: ngo-id }
      {
        name: name,
        description: description,
        category: category,
        owner: tx-sender,
        registration-block: stacks-block-height,
        stake-amount: min-ngo-stake,
        is-verified: false,
        is-active: true,
        total-projects: u0,
        total-funding-received: u0,
        reputation-score: u100 ;; Starting score
      }
    )
    
    ;; Map owner to NGO ID
    (map-set ngo-owners { owner: tx-sender } { ngo-id: ngo-id })
    
    ;; Update counters
    (var-set next-ngo-id (+ ngo-id u1))
    (var-set total-registered-ngos (+ (var-get total-registered-ngos) u1))
    
    (ok ngo-id)
  )
)

;; Create a new project (only by registered NGO)
(define-public (create-project (name (string-ascii 100))
                              (description (string-ascii 500))
                              (category (string-ascii 50))
                              (funding-goal uint)
                              (duration-blocks uint))
  (let ((project-id (var-get next-project-id))
        (ngo-data (unwrap! (get-ngo-by-owner tx-sender) err-not-found)))
    (asserts! (>= funding-goal min-project-funding) err-invalid-input)
    (asserts! (> duration-blocks u0) err-invalid-input)
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (get is-active (get ngo ngo-data)) err-invalid-status)
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    
    ;; Create project record
    (map-set projects
      { project-id: project-id }
      {
        ngo-id: (get ngo-id ngo-data),
        name: name,
        description: description,
        category: category,
        funding-goal: funding-goal,
        current-funding: u0,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height duration-blocks),
        status: "active",
        impact-metrics: "",
        beneficiaries-count: u0,
        is-public: true
      }
    )
    
    ;; Update NGO project count
    (map-set ngos
      { ngo-id: (get ngo-id ngo-data) }
      (merge (get ngo ngo-data)
             { total-projects: (+ (get total-projects (get ngo ngo-data)) u1) })
    )
    
    ;; Update counters
    (var-set next-project-id (+ project-id u1))
    (var-set total-active-projects (+ (var-get total-active-projects) u1))
    
    (ok project-id)
  )
)

;; Add stakeholder to project
(define-public (add-stakeholder (project-id uint)
                               (role (string-ascii 20))
                               (contribution uint))
  (let ((project (unwrap! (map-get? projects { project-id: project-id }) err-not-found)))
    (asserts! (is-eq (get status project) "active") err-project-not-active)
    (asserts! (or (is-eq role "donor") (is-eq role "beneficiary") (is-eq role "volunteer")) err-invalid-input)
    
    ;; Create stakeholder record
    (map-set stakeholders
      { stakeholder: tx-sender, project-id: project-id }
      {
        role: role,
        contribution-amount: contribution,
        engagement-date: stacks-block-height,
        feedback-score: u0,
        is-active: true
      }
    )
    
    (ok true)
  )
)

;; Submit impact report for project
(define-public (submit-impact-report (project-id uint)
                                    (report-id uint)
                                    (metrics (string-ascii 300)))
  (let ((project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
        (ngo-data (unwrap! (map-get? ngos { ngo-id: (get ngo-id project) }) err-not-found)))
    (asserts! (is-eq tx-sender (get owner ngo-data)) err-unauthorized)
    (asserts! (> (len metrics) u0) err-invalid-input)
    
    ;; Create impact report
    (map-set impact-reports
      { project-id: project-id, report-id: report-id }
      {
        reporter: tx-sender,
        metrics: metrics,
        verification-status: "pending",
        submission-block: stacks-block-height,
        verifier: none
      }
    )
    
    (ok true)
  )
)

;; Verify NGO (only contract owner)
(define-public (verify-ngo (ngo-id uint))
  (let ((ngo-data (unwrap! (map-get? ngos { ngo-id: ngo-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set ngos
      { ngo-id: ngo-id }
      (merge ngo-data { is-verified: true })
    )
    
    (ok true)
  )
)

;; Update project status
(define-public (update-project-status (project-id uint) (new-status (string-ascii 20)))
  (let ((project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
        (ngo-data (unwrap! (map-get? ngos { ngo-id: (get ngo-id project) }) err-not-found)))
    (asserts! (is-eq tx-sender (get owner ngo-data)) err-unauthorized)
    (asserts! (or (is-eq new-status "completed") (is-eq new-status "cancelled")) err-invalid-input)
    
    (map-set projects
      { project-id: project-id }
      (merge project { status: new-status })
    )
    
    ;; Update active projects counter if completing/cancelling
    (if (not (is-eq (get status project) new-status))
        (var-set total-active-projects (- (var-get total-active-projects) u1))
        true
    )
    
    (ok true)
  )
)

;; read only functions

;; Get NGO information
(define-read-only (get-ngo (ngo-id uint))
  (map-get? ngos { ngo-id: ngo-id })
)

;; Get NGO by owner
(define-read-only (get-ngo-by-owner (owner principal))
  (match (map-get? ngo-owners { owner: owner })
    ngo-mapping (let ((ngo-id (get ngo-id ngo-mapping)))
                      (match (map-get? ngos { ngo-id: ngo-id })
                        ngo-data (some { ngo-id: ngo-id, ngo: ngo-data })
                        none
                      )
                )
    none
  )
)

;; Get project information
(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

;; Get stakeholder information
(define-read-only (get-stakeholder (stakeholder principal) (project-id uint))
  (map-get? stakeholders { stakeholder: stakeholder, project-id: project-id })
)

;; Get impact report
(define-read-only (get-impact-report (project-id uint) (report-id uint))
  (map-get? impact-reports { project-id: project-id, report-id: report-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-ngos: (var-get total-registered-ngos),
    active-projects: (var-get total-active-projects),
    next-ngo-id: (var-get next-ngo-id),
    next-project-id: (var-get next-project-id),
    contract-paused: (var-get contract-paused)
  }
)

;; Check if NGO is verified
(define-read-only (is-ngo-verified (ngo-id uint))
  (match (map-get? ngos { ngo-id: ngo-id })
    ngo-data (get is-verified ngo-data)
    false
  )
)

;; private functions

;; Validate project parameters
(define-private (is-valid-project-params (name (string-ascii 100)) 
                                       (funding-goal uint))
  (and (> (len name) u0)
       (>= funding-goal min-project-funding))
)

;; Calculate reputation score based on completed projects
(define-private (calculate-reputation-score (ngo-id uint))
  (let ((ngo-data (unwrap-panic (map-get? ngos { ngo-id: ngo-id }))))
    ;; Simple reputation calculation: base score + completed projects bonus
    (+ u100 (* (get total-projects ngo-data) u10))
  )
)

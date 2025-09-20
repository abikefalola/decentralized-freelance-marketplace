;; Escrow Payment Smart Contract
;; Secure milestone-based payment system for freelance marketplace

;; Error codes
(define-constant ERR_UNAUTHORIZED (err u500))
(define-constant ERR_PROJECT_NOT_FOUND (err u501))
(define-constant ERR_INVALID_MILESTONE (err u502))
(define-constant ERR_INSUFFICIENT_FUNDS (err u503))
(define-constant ERR_PROJECT_COMPLETED (err u504))
(define-constant ERR_MILESTONE_COMPLETED (err u505))
(define-constant ERR_DISPUTE_ACTIVE (err u506))
(define-constant ERR_INVALID_PROPOSAL (err u507))
(define-constant ERR_PROPOSAL_EXPIRED (err u508))
(define-constant ERR_ALREADY_ACCEPTED (err u509))
(define-constant ERR_INVALID_DELIVERABLE (err u510))

;; Constants
(define-constant MIN_PROJECT_VALUE u100000) ;; 0.1 STX minimum
(define-constant MAX_PROJECT_VALUE u100000000000) ;; 100,000 STX maximum
(define-constant PROPOSAL_DURATION u14400) ;; ~10 days
(define-constant DISPUTE_WINDOW u7200) ;; ~5 days
(define-constant ARBITRATION_FEE u10000) ;; 0.01 STX
(define-constant MAX_MILESTONES u10)
(define-constant PLATFORM_FEE_RATE u250) ;; 2.5%

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var total-projects uint u0)
(define-data-var total-proposals uint u0)
(define-data-var platform-balance uint u0)
(define-data-var arbitrator-pool uint u0)

;; Project status: "open", "active", "disputed", "completed", "cancelled"
;; Milestone status: "pending", "submitted", "approved", "disputed", "paid"

;; Project structure
(define-map projects
  { project-id: uint }
  {
    client: principal,
    freelancer: (optional principal),
    title: (string-ascii 200),
    description: (string-ascii 1000),
    total-budget: uint,
    escrowed-amount: uint,
    milestone-count: uint,
    status: (string-ascii 20),
    creation-date: uint,
    deadline: uint,
    completion-date: uint,
    category: uint ;; 1-10 for different service types
  }
)

;; Milestone structure
(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    title: (string-ascii 200),
    description: (string-ascii 500),
    amount: uint,
    deadline: uint,
    deliverable-hash: (optional (buff 32)),
    status: (string-ascii 20),
    submission-date: uint,
    approval-date: uint
  }
)

;; Proposal structure
(define-map proposals
  { proposal-id: uint }
  {
    project-id: uint,
    freelancer: principal,
    bid-amount: uint,
    timeline: uint, ;; Estimated completion time in blocks
    cover-letter: (string-ascii 1000),
    milestones: (list 10 { title: (string-ascii 100), amount: uint, duration: uint }),
    submission-date: uint,
    expiry-date: uint,
    status: (string-ascii 20) ;; "pending", "accepted", "rejected", "expired"
  }
)

;; Dispute structure
(define-map disputes
  { project-id: uint }
  {
    initiator: principal,
    reason: (string-ascii 500),
    evidence-hash: (buff 32),
    arbitrator: (optional principal),
    resolution: (optional (string-ascii 500)),
    creation-date: uint,
    resolution-date: uint,
    status: (string-ascii 20), ;; "open", "assigned", "resolved"
    client-payout: uint,
    freelancer-payout: uint
  }
)

;; Arbitrator registry
(define-map authorized-arbitrators
  { arbitrator: principal }
  {
    stake-amount: uint,
    cases-resolved: uint,
    reputation-score: uint,
    specializations: (list 10 uint),
    is-active: bool,
    registration-date: uint
  }
)

;; User balances (for platform fees and dispute bonds)
(define-map user-balances
  { user: principal }
  { balance: uint, locked-amount: uint }
)

;; Read-only functions

(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (map-get? milestones { project-id: project-id, milestone-id: milestone-id })
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-dispute (project-id uint))
  (map-get? disputes { project-id: project-id })
)

(define-read-only (get-user-balance (user principal))
  (default-to
    { balance: u0, locked-amount: u0 }
    (map-get? user-balances { user: user })
  )
)

(define-read-only (get-platform-stats)
  {
    total-projects: (var-get total-projects),
    total-proposals: (var-get total-proposals),
    platform-balance: (var-get platform-balance),
    arbitrator-pool: (var-get arbitrator-pool),
    owner: (var-get contract-owner)
  }
)

(define-read-only (calculate-platform-fee (amount uint))
  (/ (* amount PLATFORM_FEE_RATE) u10000)
)

(define-read-only (is-project-active (project-id uint))
  (match (map-get? projects { project-id: project-id })
    project-data (is-eq (get status project-data) "active")
    false
  )
)

(define-read-only (get-arbitrator-info (arbitrator principal))
  (map-get? authorized-arbitrators { arbitrator: arbitrator })
)

;; Public functions

(define-public (create-project
  (title (string-ascii 200))
  (description (string-ascii 1000))
  (budget uint)
  (deadline uint)
  (category uint)
  (milestone-data (list 10 { title: (string-ascii 100), amount: uint, duration: uint }))
)
  (let (
    (project-id (+ (var-get total-projects) u1))
    (client tx-sender)
    (platform-fee (calculate-platform-fee budget))
    (total-cost (+ budget platform-fee))
  )
    (asserts! (>= budget MIN_PROJECT_VALUE) ERR_INSUFFICIENT_FUNDS)
    (asserts! (<= budget MAX_PROJECT_VALUE) ERR_INSUFFICIENT_FUNDS)
    (asserts! (> deadline block-height) ERR_INVALID_MILESTONE)
    (asserts! (<= (len milestone-data) MAX_MILESTONES) ERR_INVALID_MILESTONE)
    (asserts! (and (>= category u1) (<= category u10)) ERR_INVALID_PROPOSAL)
    
    ;; Transfer total cost to contract
    (try! (stx-transfer? total-cost client (as-contract tx-sender)))
    
    ;; Create project
    (map-set projects
      { project-id: project-id }
      {
        client: client,
        freelancer: none,
        title: title,
        description: description,
        total-budget: budget,
        escrowed-amount: budget,
        milestone-count: (len milestone-data),
        status: "open",
        creation-date: block-height,
        deadline: deadline,
        completion-date: u0,
        category: category
      }
    )
    
    ;; Create milestones
    (let (
      (milestone-creation (fold create-milestone-helper milestone-data { project-id: project-id, index: u0, success: true }))
    )
      (asserts! (get success milestone-creation) ERR_INVALID_MILESTONE)
    )
    
    ;; Update platform balance
    (var-set platform-balance (+ (var-get platform-balance) platform-fee))
    (var-set total-projects project-id)
    
    (ok project-id)
  )
)

(define-private (create-milestone-helper 
  (milestone { title: (string-ascii 100), amount: uint, duration: uint })
  (state { project-id: uint, index: uint, success: bool })
)
  (if (not (get success state))
    state
    (let (
      (milestone-id (+ (get index state) u1))
      (deadline (+ block-height (get duration milestone)))
    )
      (map-set milestones
        { project-id: (get project-id state), milestone-id: milestone-id }
        {
          title: (get title milestone),
          description: "",
          amount: (get amount milestone),
          deadline: deadline,
          deliverable-hash: none,
          status: "pending",
          submission-date: u0,
          approval-date: u0
        }
      )
      { project-id: (get project-id state), index: milestone-id, success: true }
    )
  )
)

(define-public (submit-proposal
  (project-id uint)
  (bid-amount uint)
  (timeline uint)
  (cover-letter (string-ascii 1000))
  (milestone-breakdown (list 10 { title: (string-ascii 100), amount: uint, duration: uint }))
)
  (let (
    (proposal-id (+ (var-get total-proposals) u1))
    (freelancer tx-sender)
    (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
  )
    (asserts! (is-eq (get status project) "open") ERR_PROJECT_COMPLETED)
    (asserts! (> (get deadline project) block-height) ERR_PROPOSAL_EXPIRED)
    (asserts! (>= bid-amount MIN_PROJECT_VALUE) ERR_INVALID_PROPOSAL)
    (asserts! (<= (len milestone-breakdown) MAX_MILESTONES) ERR_INVALID_MILESTONE)
    
    (map-set proposals
      { proposal-id: proposal-id }
      {
        project-id: project-id,
        freelancer: freelancer,
        bid-amount: bid-amount,
        timeline: timeline,
        cover-letter: cover-letter,
        milestones: milestone-breakdown,
        submission-date: block-height,
        expiry-date: (+ block-height PROPOSAL_DURATION),
        status: "pending"
      }
    )
    
    (var-set total-proposals proposal-id)
    (ok proposal-id)
  )
)

(define-public (accept-proposal (proposal-id uint))
  (let (
    (caller tx-sender)
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_INVALID_PROPOSAL))
    (project-id (get project-id proposal))
    (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
  )
    (asserts! (is-eq caller (get client project)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status project) "open") ERR_ALREADY_ACCEPTED)
    (asserts! (is-eq (get status proposal) "pending") ERR_INVALID_PROPOSAL)
    (asserts! (> (get expiry-date proposal) block-height) ERR_PROPOSAL_EXPIRED)
    
    ;; Update project status and assign freelancer
    (map-set projects
      { project-id: project-id }
      (merge project {
        freelancer: (some (get freelancer proposal)),
        status: "active",
        total-budget: (get bid-amount proposal)
      })
    )
    
    ;; Update proposal status
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { status: "accepted" })
    )
    
    (ok true)
  )
)

(define-public (submit-milestone-deliverable
  (project-id uint)
  (milestone-id uint)
  (deliverable-hash (buff 32))
)
  (let (
    (freelancer tx-sender)
    (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) ERR_INVALID_MILESTONE))
  )
    (asserts! (is-eq (some freelancer) (get freelancer project)) ERR_UNAUTHORIZED)
    (asserts! (is-project-active project-id) ERR_PROJECT_COMPLETED)
    (asserts! (is-eq (get status milestone) "pending") ERR_MILESTONE_COMPLETED)
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone {
        deliverable-hash: (some deliverable-hash),
        status: "submitted",
        submission-date: block-height
      })
    )
    
    (ok true)
  )
)

(define-public (approve-milestone
  (project-id uint)
  (milestone-id uint)
)
  (let (
    (client tx-sender)
    (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) ERR_INVALID_MILESTONE))
    (freelancer (unwrap! (get freelancer project) ERR_UNAUTHORIZED))
  )
    (asserts! (is-eq client (get client project)) ERR_UNAUTHORIZED)
    (asserts! (is-project-active project-id) ERR_PROJECT_COMPLETED)
    (asserts! (is-eq (get status milestone) "submitted") ERR_INVALID_MILESTONE)
    
    ;; Update milestone status
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone {
        status: "approved",
        approval-date: block-height
      })
    )
    
    ;; Transfer payment to freelancer
    (try! (as-contract (stx-transfer? (get amount milestone) tx-sender freelancer)))
    
    ;; Update project escrow balance
    (map-set projects
      { project-id: project-id }
      (merge project {
        escrowed-amount: (- (get escrowed-amount project) (get amount milestone))
      })
    )
    
    ;; Check if project is completed
    (let (
      (updated-project (unwrap-panic (map-get? projects { project-id: project-id })))
    )
      (if (is-eq (get escrowed-amount updated-project) u0)
        (map-set projects
          { project-id: project-id }
          (merge updated-project {
            status: "completed",
            completion-date: block-height
          })
        )
        true
      )
    )
    
    (ok true)
  )
)

(define-public (initiate-dispute
  (project-id uint)
  (reason (string-ascii 500))
  (evidence-hash (buff 32))
)
  (let (
    (initiator tx-sender)
    (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    (existing-dispute (map-get? disputes { project-id: project-id }))
  )
    (asserts! (is-none existing-dispute) ERR_DISPUTE_ACTIVE)
    (asserts! (is-project-active project-id) ERR_PROJECT_COMPLETED)
    (asserts! (or 
      (is-eq initiator (get client project))
      (is-eq (some initiator) (get freelancer project))
    ) ERR_UNAUTHORIZED)
    
    ;; Charge dispute fee
    (try! (stx-transfer? ARBITRATION_FEE initiator (as-contract tx-sender)))
    
    (map-set disputes
      { project-id: project-id }
      {
        initiator: initiator,
        reason: reason,
        evidence-hash: evidence-hash,
        arbitrator: none,
        resolution: none,
        creation-date: block-height,
        resolution-date: u0,
        status: "open",
        client-payout: u0,
        freelancer-payout: u0
      }
    )
    
    ;; Update project status
    (map-set projects
      { project-id: project-id }
      (merge project { status: "disputed" })
    )
    
    (var-set arbitrator-pool (+ (var-get arbitrator-pool) ARBITRATION_FEE))
    (ok true)
  )
)

(define-public (resolve-dispute
  (project-id uint)
  (client-payout uint)
  (freelancer-payout uint)
  (resolution (string-ascii 500))
)
  (let (
    (arbitrator tx-sender)
    (dispute (unwrap! (map-get? disputes { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    (arbitrator-info (unwrap! (map-get? authorized-arbitrators { arbitrator: arbitrator }) ERR_UNAUTHORIZED))
  )
    (asserts! (get is-active arbitrator-info) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status dispute) "assigned") ERR_DISPUTE_ACTIVE)
    (asserts! (is-eq (+ client-payout freelancer-payout) (get escrowed-amount project)) ERR_INSUFFICIENT_FUNDS)
    
    ;; Execute payouts
    (if (> client-payout u0)
      (try! (as-contract (stx-transfer? client-payout tx-sender (get client project))))
      true
    )
    
    (if (> freelancer-payout u0)
      (try! (as-contract (stx-transfer? freelancer-payout tx-sender (unwrap! (get freelancer project) ERR_UNAUTHORIZED))))
      true
    )
    
    ;; Update dispute
    (map-set disputes
      { project-id: project-id }
      (merge dispute {
        resolution: (some resolution),
        resolution-date: block-height,
        status: "resolved",
        client-payout: client-payout,
        freelancer-payout: freelancer-payout
      })
    )
    
    ;; Update project
    (map-set projects
      { project-id: project-id }
      (merge project {
        status: "completed",
        completion-date: block-height,
        escrowed-amount: u0
      })
    )
    
    ;; Pay arbitrator from pool
    (let (
      (arbitrator-fee (/ ARBITRATION_FEE u2)) ;; 50% of dispute fee
    )
      (try! (as-contract (stx-transfer? arbitrator-fee tx-sender arbitrator)))
      (var-set arbitrator-pool (- (var-get arbitrator-pool) arbitrator-fee))
    )
    
    ;; Update arbitrator stats
    (map-set authorized-arbitrators
      { arbitrator: arbitrator }
      (merge arbitrator-info {
        cases-resolved: (+ (get cases-resolved arbitrator-info) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (register-arbitrator (specializations (list 10 uint)))
  (let (
    (arbitrator tx-sender)
    (existing (map-get? authorized-arbitrators { arbitrator: arbitrator }))
    (stake-amount u1000000) ;; 1 STX stake
  )
    (asserts! (is-none existing) ERR_ALREADY_ACCEPTED)
    (try! (stx-transfer? stake-amount arbitrator (as-contract tx-sender)))
    
    (map-set authorized-arbitrators
      { arbitrator: arbitrator }
      {
        stake-amount: stake-amount,
        cases-resolved: u0,
        reputation-score: u100,
        specializations: specializations,
        is-active: true,
        registration-date: block-height
      }
    )
    
    (var-set arbitrator-pool (+ (var-get arbitrator-pool) stake-amount))
    (ok true)
  )
)

(define-public (assign-arbitrator (project-id uint) (arbitrator principal))
  (let (
    (caller tx-sender)
    (dispute (unwrap! (map-get? disputes { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    (arbitrator-info (unwrap! (map-get? authorized-arbitrators { arbitrator: arbitrator }) ERR_UNAUTHORIZED))
  )
    (asserts! (is-eq caller (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status dispute) "open") ERR_DISPUTE_ACTIVE)
    (asserts! (get is-active arbitrator-info) ERR_UNAUTHORIZED)
    
    (map-set disputes
      { project-id: project-id }
      (merge dispute {
        arbitrator: (some arbitrator),
        status: "assigned"
      })
    )
    
    (ok true)
  )
)

(define-public (withdraw-platform-fees (amount uint))
  (let (
    (caller tx-sender)
  )
    (asserts! (is-eq caller (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (>= (var-get platform-balance) amount) ERR_INSUFFICIENT_FUNDS)
    
    (try! (as-contract (stx-transfer? amount tx-sender caller)))
    (var-set platform-balance (- (var-get platform-balance) amount))
    
    (ok amount)
  )
)

(define-public (update-contract-owner (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; Initialize contract
(begin
  (var-set contract-owner tx-sender)
)


;; title: escrow-payment
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;


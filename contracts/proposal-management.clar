;; proposal-management
;; Municipal Proposal Management Contract for CityVote System

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-status (err u102))
(define-constant err-proposal-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-deadline-passed (err u105))
(define-constant err-unauthorized (err u106))

;; Data Variables
(define-data-var next-proposal-id uint u1)
(define-data-var total-proposals uint u0)
(define-data-var active-proposals uint u0)

;; Data Maps
(define-map proposals
  { proposal-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    budget-amount: uint,
    department: (string-ascii 50),
    proposer: principal,
    status: (string-ascii 20),
    created-at: uint,
    voting-deadline: uint,
    implementation-deadline: uint,
    votes-for: uint,
    votes-against: uint,
    total-votes: uint,
    approved: bool
  }
)

(define-map proposal-details
  { proposal-id: uint }
  {
    financial-breakdown: (string-ascii 300),
    expected-outcomes: (string-ascii 200),
    risk-assessment: (string-ascii 200),
    public-benefit: (string-ascii 200)
  }
)

(define-map proposal-categories
  { category: (string-ascii 50) }
  {
    total-budget-allocated: uint,
    proposal-count: uint,
    active-proposals: uint
  }
)

(define-map city-officials
  { official: principal }
  {
    name: (string-ascii 100),
    department: (string-ascii 50),
    role: (string-ascii 50),
    authorized: bool
  }
)

;; Authorization Functions
(define-public (authorize-official (official principal) (name (string-ascii 100)) (department (string-ascii 50)) (role (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set city-officials
      { official: official }
      {
        name: name,
        department: department,
        role: role,
        authorized: true
      }
    ))
  )
)

(define-public (revoke-official-authorization (official principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set city-officials
      { official: official }
      {
        name: "",
        department: "",
        role: "",
        authorized: false
      }
    ))
  )
)

;; Helper Functions
(define-private (is-authorized-official (official principal))
  (default-to false
    (get authorized (map-get? city-officials { official: official }))
  )
)

(define-private (increment-proposal-id)
  (let ((current-id (var-get next-proposal-id)))
    (var-set next-proposal-id (+ current-id u1))
    current-id
  )
)

;; Proposal Creation Functions
(define-public (create-proposal 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (category (string-ascii 50))
    (budget-amount uint)
    (department (string-ascii 50))
    (voting-deadline uint)
    (implementation-deadline uint)
  )
  (let ((proposal-id (increment-proposal-id)))
    (begin
      (asserts! (is-authorized-official tx-sender) err-unauthorized)
      (asserts! (> budget-amount u0) err-invalid-amount)
      (asserts! (> voting-deadline stacks-block-height) err-deadline-passed)
      
      (map-set proposals
        { proposal-id: proposal-id }
        {
          title: title,
          description: description,
          category: category,
          budget-amount: budget-amount,
          department: department,
          proposer: tx-sender,
          status: "active",
          created-at: stacks-block-height,
          voting-deadline: voting-deadline,
          implementation-deadline: implementation-deadline,
          votes-for: u0,
          votes-against: u0,
          total-votes: u0,
          approved: false
        }
      )
      
      ;; Update statistics
      (var-set total-proposals (+ (var-get total-proposals) u1))
      (var-set active-proposals (+ (var-get active-proposals) u1))
      
      ;; Update category statistics
      (update-category-stats category u1)
      
      (print { event: "proposal-created", proposal-id: proposal-id, title: title })
      (ok proposal-id)
    )
  )
)

(define-public (add-proposal-details
    (proposal-id uint)
    (financial-breakdown (string-ascii 300))
    (expected-outcomes (string-ascii 200))
    (risk-assessment (string-ascii 200))
    (public-benefit (string-ascii 200))
  )
  (let ((proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found)))
    (begin
      (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
      (asserts! (is-eq (get status proposal) "active") err-invalid-status)
      
      (map-set proposal-details
        { proposal-id: proposal-id }
        {
          financial-breakdown: financial-breakdown,
          expected-outcomes: expected-outcomes,
          risk-assessment: risk-assessment,
          public-benefit: public-benefit
        }
      )
      
      (print { event: "proposal-details-added", proposal-id: proposal-id })
      (ok true)
    )
  )
)

;; Proposal Status Management
(define-public (update-proposal-status (proposal-id uint) (new-status (string-ascii 20)))
  (let ((proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found)))
    (begin
      (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get proposer proposal))) err-unauthorized)
      
      (map-set proposals
        { proposal-id: proposal-id }
        (merge proposal { status: new-status })
      )
      
      (print { event: "proposal-status-updated", proposal-id: proposal-id, status: new-status })
      (ok true)
    )
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let ((proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found)))
    (begin
      (asserts! (is-authorized-official tx-sender) err-unauthorized)
      (asserts! (>= stacks-block-height (get voting-deadline proposal)) err-deadline-passed)
      
      (let ((approved (> (get votes-for proposal) (get votes-against proposal))))
        (map-set proposals
          { proposal-id: proposal-id }
          (merge proposal { 
            status: (if approved "approved" "rejected"),
            approved: approved
          })
        )
        
        (if (is-eq (get status proposal) "active")
          (var-set active-proposals (- (var-get active-proposals) u1))
          false
        )
        
        (print { event: "proposal-finalized", proposal-id: proposal-id, approved: approved })
        (ok approved)
      )
    )
  )
)

;; Voting Update Functions (called by voting contract)
(define-public (update-vote-counts (proposal-id uint) (votes-for uint) (votes-against uint))
  (let ((proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) err-not-found)))
    (begin
      ;; Note: In a real implementation, this would be restricted to the voting contract
      (asserts! (is-eq (get status proposal) "active") err-invalid-status)
      
      (map-set proposals
        { proposal-id: proposal-id }
        (merge proposal {
          votes-for: votes-for,
          votes-against: votes-against,
          total-votes: (+ votes-for votes-against)
        })
      )
      
      (print { event: "votes-updated", proposal-id: proposal-id, for: votes-for, against: votes-against })
      (ok true)
    )
  )
)

;; Category Management
(define-private (update-category-stats (category (string-ascii 50)) (increment uint))
  (let ((current-stats (default-to { total-budget-allocated: u0, proposal-count: u0, active-proposals: u0 }
                                   (map-get? proposal-categories { category: category }))))
    (map-set proposal-categories
      { category: category }
      {
        total-budget-allocated: (get total-budget-allocated current-stats),
        proposal-count: (+ (get proposal-count current-stats) increment),
        active-proposals: (+ (get active-proposals current-stats) increment)
      }
    )
  )
)

;; Read-only Functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? proposal-details { proposal-id: proposal-id })
)

(define-read-only (get-proposal-count)
  (var-get total-proposals)
)

(define-read-only (get-active-proposals-count)
  (var-get active-proposals)
)

(define-read-only (get-category-stats (category (string-ascii 50)))
  (map-get? proposal-categories { category: category })
)

(define-read-only (is-official-authorized (official principal))
  (is-authorized-official official)
)

(define-read-only (get-official-info (official principal))
  (map-get? city-officials { official: official })
)


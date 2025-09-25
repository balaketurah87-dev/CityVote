;; voting-system
;; Municipal Voting System Contract for CityVote

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-voted (err u202))
(define-constant err-not-eligible (err u203))
(define-constant err-voting-closed (err u204))
(define-constant err-invalid-vote (err u205))
(define-constant err-already-registered (err u206))
(define-constant err-invalid-proposal (err u207))
(define-constant err-unauthorized (err u208))

;; Data Variables
(define-data-var total-registered-voters uint u0)
(define-data-var total-votes-cast uint u0)
(define-data-var voting-active bool true)

;; Data Maps
(define-map registered-voters
  { voter: principal }
  {
    name: (string-ascii 100),
    address: (string-ascii 200),
    ward: (string-ascii 50),
    voter-id: (string-ascii 50),
    registration-date: uint,
    eligible: bool,
    total-votes-cast: uint
  }
)

(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  {
    vote: (string-ascii 10),
    vote-weight: uint,
    timestamp: uint,
    reasoning: (string-ascii 200)
  }
)

(define-map proposal-vote-counts
  { proposal-id: uint }
  {
    votes-for: uint,
    votes-against: uint,
    total-votes: uint,
    unique-voters: uint,
    voting-deadline: uint,
    voting-active: bool
  }
)

(define-map voter-history
  { voter: principal }
  {
    participated-proposals: (list 20 uint),
    last-vote-date: uint,
    vote-streak: uint,
    total-participation: uint
  }
)

(define-map ward-statistics
  { ward: (string-ascii 50) }
  {
    total-voters: uint,
    active-voters: uint,
    total-votes-cast: uint,
    participation-rate: uint
  }
)

;; Voter Registration Functions
(define-public (register-voter 
    (voter principal)
    (name (string-ascii 100))
    (address (string-ascii 200))
    (ward (string-ascii 50))
    (voter-id (string-ascii 50))
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? registered-voters { voter: voter })) err-already-registered)
    
    (map-set registered-voters
      { voter: voter }
      {
        name: name,
        address: address,
        ward: ward,
        voter-id: voter-id,
        registration-date: stacks-block-height,
        eligible: true,
        total-votes-cast: u0
      }
    )
    
    ;; Initialize voter history
    (map-set voter-history
      { voter: voter }
      {
        participated-proposals: (list),
        last-vote-date: u0,
        vote-streak: u0,
        total-participation: u0
      }
    )
    
    ;; Update statistics
    (var-set total-registered-voters (+ (var-get total-registered-voters) u1))
    (update-ward-stats ward u1)
    
    (print { event: "voter-registered", voter: voter, name: name, ward: ward })
    (ok true)
  )
)

(define-public (update-voter-eligibility (voter principal) (eligible bool))
  (let ((voter-info (unwrap! (map-get? registered-voters { voter: voter }) err-not-found)))
    (begin
      (asserts! (is-eq tx-sender contract-owner) err-owner-only)
      
      (map-set registered-voters
        { voter: voter }
        (merge voter-info { eligible: eligible })
      )
      
      (print { event: "voter-eligibility-updated", voter: voter, eligible: eligible })
      (ok true)
    )
  )
)

;; Voting Functions
(define-public (initialize-proposal-voting (proposal-id uint) (voting-deadline uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? proposal-vote-counts { proposal-id: proposal-id })) err-invalid-proposal)
    
    (map-set proposal-vote-counts
      { proposal-id: proposal-id }
      {
        votes-for: u0,
        votes-against: u0,
        total-votes: u0,
        unique-voters: u0,
        voting-deadline: voting-deadline,
        voting-active: true
      }
    )
    
    (print { event: "proposal-voting-initialized", proposal-id: proposal-id, deadline: voting-deadline })
    (ok true)
  )
)

(define-public (cast-vote 
    (proposal-id uint)
    (vote (string-ascii 10))
    (reasoning (string-ascii 200))
  )
  (let (
    (voter-info (unwrap! (map-get? registered-voters { voter: tx-sender }) err-not-eligible))
    (vote-counts (unwrap! (map-get? proposal-vote-counts { proposal-id: proposal-id }) err-invalid-proposal))
    (existing-vote (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender }))
  )
    (begin
      ;; Validation checks
      (asserts! (get eligible voter-info) err-not-eligible)
      (asserts! (get voting-active vote-counts) err-voting-closed)
      (asserts! (<= stacks-block-height (get voting-deadline vote-counts)) err-voting-closed)
      (asserts! (is-none existing-vote) err-already-voted)
      (asserts! (or (is-eq vote "for") (is-eq vote "against")) err-invalid-vote)
      
      ;; Record the vote
      (map-set proposal-votes
        { proposal-id: proposal-id, voter: tx-sender }
        {
          vote: vote,
          vote-weight: u1,
          timestamp: stacks-block-height,
          reasoning: reasoning
        }
      )
      
      ;; Update vote counts
      (let (
        (new-for (if (is-eq vote "for") (+ (get votes-for vote-counts) u1) (get votes-for vote-counts)))
        (new-against (if (is-eq vote "against") (+ (get votes-against vote-counts) u1) (get votes-against vote-counts)))
        (new-total (+ (get total-votes vote-counts) u1))
        (new-unique (+ (get unique-voters vote-counts) u1))
      )
        (map-set proposal-vote-counts
          { proposal-id: proposal-id }
          (merge vote-counts {
            votes-for: new-for,
            votes-against: new-against,
            total-votes: new-total,
            unique-voters: new-unique
          })
        )
      )
      
      ;; Update voter statistics
      (update-voter-participation tx-sender proposal-id)
      
      ;; Update global statistics
      (var-set total-votes-cast (+ (var-get total-votes-cast) u1))
      
      (print { 
        event: "vote-cast", 
        voter: tx-sender, 
        proposal-id: proposal-id, 
        vote: vote,
        timestamp: stacks-block-height
      })
      (ok true)
    )
  )
)

(define-public (close-proposal-voting (proposal-id uint))
  (let ((vote-counts (unwrap! (map-get? proposal-vote-counts { proposal-id: proposal-id }) err-invalid-proposal)))
    (begin
      (asserts! (is-eq tx-sender contract-owner) err-owner-only)
      (asserts! (get voting-active vote-counts) err-voting-closed)
      
      (map-set proposal-vote-counts
        { proposal-id: proposal-id }
        (merge vote-counts { voting-active: false })
      )
      
      (print { 
        event: "voting-closed", 
        proposal-id: proposal-id, 
        final-for: (get votes-for vote-counts),
        final-against: (get votes-against vote-counts)
      })
      (ok true)
    )
  )
)

;; Helper Functions
(define-private (update-voter-participation (voter principal) (proposal-id uint))
  (let ((voter-info (unwrap-panic (map-get? registered-voters { voter: voter })))
        (history (default-to 
                  { participated-proposals: (list), last-vote-date: u0, vote-streak: u0, total-participation: u0 }
                  (map-get? voter-history { voter: voter }))))
    (begin
      ;; Update voter's total votes cast
      (map-set registered-voters
        { voter: voter }
        (merge voter-info { total-votes-cast: (+ (get total-votes-cast voter-info) u1) })
      )
      
      ;; Update voting history
      (map-set voter-history
        { voter: voter }
        {
          participated-proposals: (unwrap-panic (as-max-len? (append (get participated-proposals history) proposal-id) u20)),
          last-vote-date: stacks-block-height,
          vote-streak: (+ (get vote-streak history) u1),
          total-participation: (+ (get total-participation history) u1)
        }
      )
    )
  )
)

(define-private (update-ward-stats (ward (string-ascii 50)) (increment uint))
  (let ((current-stats (default-to 
                        { total-voters: u0, active-voters: u0, total-votes-cast: u0, participation-rate: u0 }
                        (map-get? ward-statistics { ward: ward }))))
    (map-set ward-statistics
      { ward: ward }
      {
        total-voters: (+ (get total-voters current-stats) increment),
        active-voters: (get active-voters current-stats),
        total-votes-cast: (get total-votes-cast current-stats),
        participation-rate: (get participation-rate current-stats)
      }
    )
  )
)

;; Administrative Functions
(define-public (toggle-voting-system (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set voting-active active)
    (print { event: "voting-system-toggled", active: active })
    (ok true)
  )
)

(define-public (bulk-register-voters (voters (list 10 { voter: principal, name: (string-ascii 100), address: (string-ascii 200), ward: (string-ascii 50), voter-id: (string-ascii 50) })))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map register-voter-from-bulk voters))
  )
)

(define-private (register-voter-from-bulk (voter-data { voter: principal, name: (string-ascii 100), address: (string-ascii 200), ward: (string-ascii 50), voter-id: (string-ascii 50) }))
  (register-voter 
    (get voter voter-data)
    (get name voter-data)
    (get address voter-data)
    (get ward voter-data)
    (get voter-id voter-data)
  )
)

;; Read-only Functions
(define-read-only (get-voter-info (voter principal))
  (map-get? registered-voters { voter: voter })
)

(define-read-only (get-voter-history (voter principal))
  (map-get? voter-history { voter: voter })
)

(define-read-only (get-proposal-vote-counts (proposal-id uint))
  (map-get? proposal-vote-counts { proposal-id: proposal-id })
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-ward-statistics (ward (string-ascii 50)))
  (map-get? ward-statistics { ward: ward })
)

(define-read-only (get-total-registered-voters)
  (var-get total-registered-voters)
)

(define-read-only (get-total-votes-cast)
  (var-get total-votes-cast)
)

(define-read-only (is-voting-active)
  (var-get voting-active)
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? proposal-votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (is-eligible-voter (voter principal))
  (default-to false
    (get eligible (map-get? registered-voters { voter: voter }))
  )
)


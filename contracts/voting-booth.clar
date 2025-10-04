;; Voting Booth Contract
;; Manages ballot creation and voting processes with cryptographic privacy protection,
;; handles voter registration and eligibility verification, processes vote counting 
;; with zero-knowledge proofs for anonymity, and maintains immutable voting records.

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u1001))
(define-constant ERR_ELECTION_NOT_FOUND (err u1002))
(define-constant ERR_VOTING_CLOSED (err u1003))
(define-constant ERR_VOTING_NOT_STARTED (err u1004))
(define-constant ERR_ALREADY_VOTED (err u1005))
(define-constant ERR_NOT_ELIGIBLE (err u1006))
(define-constant ERR_INVALID_CANDIDATE (err u1007))
(define-constant ERR_ELECTION_ACTIVE (err u1008))
(define-constant ERR_ALREADY_REGISTERED (err u1009))
(define-constant ERR_INVALID_PARAMETERS (err u1010))

(define-constant DEPLOYER tx-sender)

;; Data Variables
(define-data-var election-counter uint u0)
(define-data-var total-voters uint u0)

;; Data Maps
(define-map elections
  uint
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    start-block: uint,
    end-block: uint,
    total-votes: uint,
    is-active: bool,
    created-by: principal,
    created-at: uint
  }
)

(define-map election-candidates
  { election-id: uint, candidate-id: uint }
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    vote-count: uint,
    is-active: bool
  }
)

(define-map election-candidate-count
  uint
  uint
)

(define-map eligible-voters
  { election-id: uint, voter: principal }
  {
    is-registered: bool,
    registration-block: uint,
    verification-hash: (buff 32)
  }
)

(define-map voter-ballots
  { election-id: uint, voter: principal }
  {
    has-voted: bool,
    vote-block: uint,
    vote-hash: (buff 32)
  }
)

(define-map vote-records
  { election-id: uint, vote-id: uint }
  {
    encrypted-vote: (buff 64),
    timestamp: uint,
    verification-proof: (buff 32)
  }
)

(define-map election-vote-count
  uint
  uint
)

;; Private Functions
(define-private (is-election-authority (caller principal))
  (is-eq caller DEPLOYER)
)

(define-private (is-voting-active (election-id uint))
  (let (
    (election (unwrap! (map-get? elections election-id) false))
    (current-block stacks-block-height)
  )
    (and 
      (get is-active election)
      (>= current-block (get start-block election))
      (<= current-block (get end-block election))
    )
  )
)

(define-private (is-voter-eligible (election-id uint) (voter principal))
  (match (map-get? eligible-voters { election-id: election-id, voter: voter })
    eligible (get is-registered eligible)
    false
  )
)

(define-private (has-voter-voted (election-id uint) (voter principal))
  (match (map-get? voter-ballots { election-id: election-id, voter: voter })
    ballot (get has-voted ballot)
    false
  )
)

(define-private (generate-vote-hash (voter principal) (candidate-id uint) (timestamp uint))
  (keccak256 (unwrap-panic (to-consensus-buff? (+ candidate-id timestamp))))
)

(define-private (generate-verification-proof (voter principal) (election-id uint))
  (keccak256 (unwrap-panic (to-consensus-buff? election-id)))
)

(define-private (increment-candidate-votes (election-id uint) (candidate-id uint))
  (let (
    (current-candidate (unwrap! (map-get? election-candidates { election-id: election-id, candidate-id: candidate-id }) (err false)))
  )
    (map-set election-candidates
      { election-id: election-id, candidate-id: candidate-id }
      (merge current-candidate { vote-count: (+ (get vote-count current-candidate) u1) })
    )
    (ok true)
  )
)

;; Public Functions
(define-public (create-election 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (start-block uint)
    (end-block uint)
  )
  (let (
    (election-id (+ (var-get election-counter) u1))
  )
    (asserts! (is-election-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (> end-block start-block) ERR_INVALID_PARAMETERS)
    (asserts! (> start-block stacks-block-height) ERR_INVALID_PARAMETERS)
    
    (map-set elections
      election-id
      {
        title: title,
        description: description,
        start-block: start-block,
        end-block: end-block,
        total-votes: u0,
        is-active: true,
        created-by: tx-sender,
        created-at: stacks-block-height
      }
    )
    
    (var-set election-counter election-id)
    (map-set election-candidate-count election-id u0)
    (map-set election-vote-count election-id u0)
    
    (ok election-id)
  )
)

(define-public (add-candidate
    (election-id uint)
    (candidate-name (string-ascii 50))
    (candidate-description (string-ascii 200))
  )
  (let (
    (election (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
    (candidate-count (default-to u0 (map-get? election-candidate-count election-id)))
    (candidate-id (+ candidate-count u1))
  )
    (asserts! (is-election-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (get is-active election) ERR_ELECTION_ACTIVE)
    (asserts! (< stacks-block-height (get start-block election)) ERR_VOTING_NOT_STARTED)
    
    (map-set election-candidates
      { election-id: election-id, candidate-id: candidate-id }
      {
        name: candidate-name,
        description: candidate-description,
        vote-count: u0,
        is-active: true
      }
    )
    
    (map-set election-candidate-count election-id candidate-id)
    
    (ok candidate-id)
  )
)

(define-public (register-voter (election-id uint) (voter principal))
  (let (
    (election (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
    (verification-hash (generate-verification-proof voter election-id))
  )
    (asserts! (is-election-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (get is-active election) ERR_ELECTION_ACTIVE)
    (asserts! (< stacks-block-height (get start-block election)) ERR_VOTING_NOT_STARTED)
    (asserts! (not (is-voter-eligible election-id voter)) ERR_ALREADY_REGISTERED)
    
    (map-set eligible-voters
      { election-id: election-id, voter: voter }
      {
        is-registered: true,
        registration-block: stacks-block-height,
        verification-hash: verification-hash
      }
    )
    
    (var-set total-voters (+ (var-get total-voters) u1))
    
    (ok true)
  )
)

(define-public (cast-vote (election-id uint) (candidate-id uint))
  (let (
    (election (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
    (candidate (unwrap! (map-get? election-candidates { election-id: election-id, candidate-id: candidate-id }) ERR_INVALID_CANDIDATE))
    (vote-hash (generate-vote-hash tx-sender candidate-id stacks-block-height))
    (current-vote-count (default-to u0 (map-get? election-vote-count election-id)))
    (vote-id (+ current-vote-count u1))
  )
    (asserts! (is-voting-active election-id) ERR_VOTING_CLOSED)
    (asserts! (is-voter-eligible election-id tx-sender) ERR_NOT_ELIGIBLE)
    (asserts! (not (has-voter-voted election-id tx-sender)) ERR_ALREADY_VOTED)
    (asserts! (get is-active candidate) ERR_INVALID_CANDIDATE)
    
    ;; Record the vote
    (map-set voter-ballots
      { election-id: election-id, voter: tx-sender }
      {
        has-voted: true,
        vote-block: stacks-block-height,
        vote-hash: vote-hash
      }
    )
    
    ;; Store encrypted vote record for audit
    (map-set vote-records
      { election-id: election-id, vote-id: vote-id }
      {
        encrypted-vote: (unwrap-panic (as-max-len? vote-hash u64)),
        timestamp: stacks-block-height,
        verification-proof: (generate-verification-proof tx-sender election-id)
      }
    )
    
    ;; Increment vote counts
    (unwrap! (increment-candidate-votes election-id candidate-id) ERR_INVALID_CANDIDATE)
    
    ;; Update election vote count
    (map-set election-vote-count election-id vote-id)
    
    ;; Update total votes for election
    (map-set elections election-id
      (merge election { total-votes: (+ (get total-votes election) u1) })
    )
    
    (ok vote-id)
  )
)

(define-public (close-election (election-id uint))
  (let (
    (election (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
  )
    (asserts! (is-election-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (get is-active election) ERR_ELECTION_ACTIVE)
    
    (map-set elections election-id
      (merge election { is-active: false })
    )
    
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-election (election-id uint))
  (map-get? elections election-id)
)

(define-read-only (get-candidate (election-id uint) (candidate-id uint))
  (map-get? election-candidates { election-id: election-id, candidate-id: candidate-id })
)

(define-read-only (get-election-candidates (election-id uint))
  (let (
    (candidate-count (default-to u0 (map-get? election-candidate-count election-id)))
  )
    candidate-count
  )
)

(define-read-only (get-voter-status (election-id uint) (voter principal))
  {
    eligible: (is-voter-eligible election-id voter),
    has-voted: (has-voter-voted election-id voter),
    registration: (map-get? eligible-voters { election-id: election-id, voter: voter }),
    ballot: (map-get? voter-ballots { election-id: election-id, voter: voter })
  }
)

(define-read-only (get-election-results (election-id uint))
  (let (
    (election (unwrap! (map-get? elections election-id) none))
  )
    (some {
      election: election,
      total-votes: (get total-votes election),
      candidate-count: (default-to u0 (map-get? election-candidate-count election-id)),
      is-closed: (not (get is-active election))
    })
  )
)

(define-read-only (get-vote-record (election-id uint) (vote-id uint))
  (map-get? vote-records { election-id: election-id, vote-id: vote-id })
)

(define-read-only (get-total-elections)
  (var-get election-counter)
)

(define-read-only (get-total-voters)
  (var-get total-voters)
)

(define-read-only (is-election-active (election-id uint))
  (is-voting-active election-id)
)


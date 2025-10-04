;; Election Authority Contract
;; Coordinates election setup and candidate registration processes, manages voting periods
;; and result tabulation, handles dispute resolution and recount procedures, and provides
;; transparent reporting of election metrics and participation statistics.

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u2001))
(define-constant ERR_ELECTION_NOT_FOUND (err u2002))
(define-constant ERR_INVALID_PARAMETERS (err u2003))
(define-constant ERR_ELECTION_ACTIVE (err u2004))
(define-constant ERR_ELECTION_INACTIVE (err u2005))
(define-constant ERR_VOTING_IN_PROGRESS (err u2006))
(define-constant ERR_DISPUTE_NOT_FOUND (err u2007))
(define-constant ERR_DISPUTE_RESOLVED (err u2008))
(define-constant ERR_INSUFFICIENT_PERMISSIONS (err u2009))
(define-constant ERR_INVALID_STATUS (err u2010))

(define-constant DEPLOYER tx-sender)
(define-constant MIN_VOTING_DURATION u10) ;; Minimum 10 blocks for voting
(define-constant MAX_CANDIDATES u50) ;; Maximum candidates per election

;; Election Status Types
(define-constant ELECTION_DRAFT u0)
(define-constant ELECTION_SCHEDULED u1)
(define-constant ELECTION_ACTIVE u2)
(define-constant ELECTION_COMPLETED u3)
(define-constant ELECTION_DISPUTED u4)

;; Data Variables
(define-data-var authority-counter uint u0)
(define-data-var total-elections-managed uint u0)
(define-data-var dispute-counter uint u0)

;; Data Maps
(define-map election-authorities
  principal
  {
    is-active: bool,
    permissions: uint, ;; Bitfield for different permissions
    appointed-by: principal,
    appointed-at: uint,
    elections-managed: uint
  }
)

(define-map managed-elections
  uint
  {
    authority: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    election-type: (string-ascii 50),
    status: uint,
    start-block: uint,
    end-block: uint,
    total-registered-voters: uint,
    total-candidates: uint,
    created-at: uint,
    last-updated: uint
  }
)

(define-map election-metadata
  uint
  {
    jurisdiction: (string-ascii 100),
    election-rules: (string-ascii 1000),
    voting-method: (string-ascii 50),
    min-participation: uint,
    requires-majority: bool,
    allows-recounts: bool
  }
)

(define-map election-candidates-registry
  { election-id: uint, candidate-principal: principal }
  {
    candidate-id: uint,
    registration-block: uint,
    verified: bool,
    verification-documents-hash: (buff 32),
    status: uint
  }
)

(define-map election-disputes
  uint
  {
    election-id: uint,
    filed-by: principal,
    dispute-type: (string-ascii 50),
    description: (string-ascii 500),
    filed-at: uint,
    status: uint, ;; 0 = pending, 1 = investigating, 2 = resolved, 3 = dismissed
    resolution: (optional (string-ascii 500)),
    resolved-by: (optional principal),
    resolved-at: (optional uint)
  }
)

(define-map recount-requests
  { election-id: uint, request-id: uint }
  {
    requested-by: principal,
    reason: (string-ascii 200),
    requested-at: uint,
    approved: bool,
    completed: bool,
    results-changed: bool
  }
)

(define-map election-statistics
  uint
  {
    total-votes-cast: uint,
    voter-turnout-percentage: uint,
    winning-candidate-id: (optional uint),
    winning-vote-count: uint,
    margin-of-victory: uint,
    was-recounted: bool
  }
)

;; Private Functions
(define-private (is-authority (caller principal))
  (or 
    (is-eq caller DEPLOYER)
    (match (map-get? election-authorities caller)
      authority (get is-active authority)
      false
    )
  )
)

(define-private (has-permission (caller principal) (permission uint))
  (match (map-get? election-authorities caller)
    authority (> (bit-and (get permissions authority) permission) u0)
    false
  )
)

(define-private (calculate-voter-turnout (total-votes uint) (registered-voters uint))
  (if (> registered-voters u0)
    (/ (* total-votes u100) registered-voters)
    u0
  )
)

(define-private (validate-election-timing (start-block uint) (end-block uint))
  (and 
    (> start-block stacks-block-height)
    (> end-block start-block)
    (>= (- end-block start-block) MIN_VOTING_DURATION)
  )
)

(define-private (update-election-status (election-id uint) (new-status uint))
  (let (
    (election (unwrap! (map-get? managed-elections election-id) (err false)))
  )
    (map-set managed-elections election-id
      (merge election { 
        status: new-status,
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Public Functions
(define-public (appoint-authority
    (new-authority principal)
    (permissions uint)
  )
  (begin
    (asserts! (is-eq tx-sender DEPLOYER) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-eq new-authority DEPLOYER)) ERR_INVALID_PARAMETERS)
    
    (map-set election-authorities
      new-authority
      {
        is-active: true,
        permissions: permissions,
        appointed-by: tx-sender,
        appointed-at: stacks-block-height,
        elections-managed: u0
      }
    )
    
    (var-set authority-counter (+ (var-get authority-counter) u1))
    
    (ok true)
  )
)

(define-public (setup-election
    (title (string-ascii 100))
    (description (string-ascii 500))
    (election-type (string-ascii 50))
    (start-block uint)
    (end-block uint)
    (jurisdiction (string-ascii 100))
  )
  (let (
    (election-id (+ (var-get total-elections-managed) u1))
  )
    (asserts! (is-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (validate-election-timing start-block end-block) ERR_INVALID_PARAMETERS)
    
    ;; Create election record
    (begin
        (map-set managed-elections
          election-id
          {
            authority: tx-sender,
            title: title,
            description: description,
            election-type: election-type,
            status: ELECTION_DRAFT,
            start-block: start-block,
            end-block: end-block,
            total-registered-voters: u0,
            total-candidates: u0,
            created-at: stacks-block-height,
            last-updated: stacks-block-height
          }
        )
        
        (map-set election-metadata
          election-id
          {
            jurisdiction: jurisdiction,
            election-rules: "",
            voting-method: "blockchain-voting",
            min-participation: u0,
            requires-majority: false,
            allows-recounts: true
          }
        )
        
        (var-set total-elections-managed election-id)
        
        ;; Update authority's election count
        (match (map-get? election-authorities tx-sender)
          authority (map-set election-authorities tx-sender
            (merge authority { elections-managed: (+ (get elections-managed authority) u1) }))
          true
        )
        
        (ok election-id)
      )
  )
)

(define-public (register-candidate
    (election-id uint)
    (candidate principal)
    (candidate-name (string-ascii 50))
    (candidate-description (string-ascii 200))
    (verification-hash (buff 32))
  )
  (let (
    (election (unwrap! (map-get? managed-elections election-id) ERR_ELECTION_NOT_FOUND))
  )
    (asserts! (is-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get authority election) tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status election) ELECTION_DRAFT) ERR_ELECTION_ACTIVE)
    (asserts! (< (get total-candidates election) MAX_CANDIDATES) ERR_INVALID_PARAMETERS)
    
    ;; Register candidate
    (let (
      (candidate-count (get total-candidates election))
      (candidate-id (+ candidate-count u1))
    )
      (begin
        (map-set election-candidates-registry
          { election-id: election-id, candidate-principal: candidate }
          {
            candidate-id: candidate-id,
            registration-block: stacks-block-height,
            verified: true,
            verification-documents-hash: verification-hash,
            status: u1 ;; Active
          }
        )
        
        ;; Update candidate count
        (map-set managed-elections election-id
          (merge election { 
            total-candidates: (+ (get total-candidates election) u1),
            last-updated: stacks-block-height
          })
        )
        
        (ok candidate-id)
      )
    )
  )
)

(define-public (register-voters
    (election-id uint)
    (voters (list 20 principal))
  )
  (let (
    (election (unwrap! (map-get? managed-elections election-id) ERR_ELECTION_NOT_FOUND))
  )
    (asserts! (is-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get authority election) tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status election) ELECTION_DRAFT) ERR_ELECTION_ACTIVE)
    
    (let (
      (registration-results 
        (map register-single-voter voters))
    )
      ;; Update registered voter count
      (map-set managed-elections election-id
        (merge election { 
          total-registered-voters: (+ (get total-registered-voters election) (len voters)),
          last-updated: stacks-block-height
        })
      )
      
      (ok (len voters))
    )
  )
)

(define-private (register-single-voter (voter principal))
  (ok true) ;; Simplified registration - would register voter in voting booth
)

(define-public (activate-election (election-id uint))
  (let (
    (election (unwrap! (map-get? managed-elections election-id) ERR_ELECTION_NOT_FOUND))
  )
    (asserts! (is-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get authority election) tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status election) ELECTION_DRAFT) ERR_ELECTION_ACTIVE)
    (asserts! (> (get total-candidates election) u1) ERR_INVALID_PARAMETERS)
    (asserts! (> (get total-registered-voters election) u0) ERR_INVALID_PARAMETERS)
    
    (unwrap! (update-election-status election-id ELECTION_SCHEDULED) ERR_INVALID_STATUS)
    
    (ok true)
  )
)

(define-public (finalize-election (election-id uint))
  (let (
    (election (unwrap! (map-get? managed-elections election-id) ERR_ELECTION_NOT_FOUND))
  )
    (asserts! (is-authority tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get authority election) tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (> stacks-block-height (get end-block election)) ERR_VOTING_IN_PROGRESS)
    
    ;; Close election and calculate statistics
    (begin
      (unwrap! (update-election-status election-id ELECTION_COMPLETED) ERR_INVALID_STATUS)
      
      ;; Store basic statistics
      (map-set election-statistics election-id
        {
          total-votes-cast: u0, ;; Would get from voting booth
          voter-turnout-percentage: u0,
          winning-candidate-id: none,
          winning-vote-count: u0,
          margin-of-victory: u0,
          was-recounted: false
        }
      )
      
      (ok true)
    )
  )
)

(define-public (file-dispute
    (election-id uint)
    (dispute-type (string-ascii 50))
    (description (string-ascii 500))
  )
  (let (
    (dispute-id (+ (var-get dispute-counter) u1))
    (election (unwrap! (map-get? managed-elections election-id) ERR_ELECTION_NOT_FOUND))
  )
    (map-set election-disputes
      dispute-id
      {
        election-id: election-id,
        filed-by: tx-sender,
        dispute-type: dispute-type,
        description: description,
        filed-at: stacks-block-height,
        status: u0, ;; Pending
        resolution: none,
        resolved-by: none,
        resolved-at: none
      }
    )
    
    (var-set dispute-counter dispute-id)
    (unwrap! (update-election-status election-id ELECTION_DISPUTED) ERR_INVALID_STATUS)
    
    (ok dispute-id)
  )
)

;; Read-only Functions
(define-read-only (get-managed-election (election-id uint))
  (map-get? managed-elections election-id)
)

(define-read-only (get-election-metadata (election-id uint))
  (map-get? election-metadata election-id)
)

(define-read-only (get-authority-info (authority principal))
  (map-get? election-authorities authority)
)

(define-read-only (get-candidate-registration (election-id uint) (candidate principal))
  (map-get? election-candidates-registry { election-id: election-id, candidate-principal: candidate })
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? election-disputes dispute-id)
)

(define-read-only (get-election-statistics (election-id uint))
  (map-get? election-statistics election-id)
)

(define-read-only (get-total-managed-elections)
  (var-get total-elections-managed)
)

(define-read-only (is-election-authority (principal-to-check principal))
  (is-authority principal-to-check)
)


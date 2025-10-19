;; Multi-Party Escrow System
;; Secure transactions between buyer, seller, and arbiter with comprehensive dispute resolution

;; Error constants
(define-constant ERR-MISSING (err u404))
(define-constant ERR-FORBIDDEN (err u401))
(define-constant ERR-BAD-STATE (err u400))
(define-constant ERR-BAD-PARAMS (err u422))
(define-constant ERR-DUPLICATE (err u409))
(define-constant ERR-LOW-BALANCE (err u402))
(define-constant ERR-TIMEOUT (err u408))
(define-constant ERR-PAUSED (err u503))
(define-constant ERR-XFER-FAIL (err u500))
(define-constant ERR-BAD-PERCENT (err u423))
(define-constant ERR-INACTIVE (err u424))

;; Contract constants
(define-constant SYSTEM-OWNER tx-sender)
(define-constant MAX-FEE-PERCENT u1000)    ;; 10%
(define-constant MAX-BLOCK-DURATION u52560)   ;; ~1 year in blocks
(define-constant MIN-ESCROW-AMOUNT u1000)      ;; Minimum escrow amount (0.001 STX)
(define-constant MAX-PROTOCOL-PERCENT u500) ;; 5%
(define-constant MIN-REASON-LEN u10)
(define-constant MAX-REASON-LEN u256)
(define-constant MAX-NAME-LEN u64)
(define-constant PRECISION-SCALE u10000) ;; 100.00%

;; Data variables
(define-data-var escrow-counter uint u1)
(define-data-var system-fee uint u50)  ;; 0.5%
(define-data-var fee-collector principal SYSTEM-OWNER)
(define-data-var is-paused bool false)
(define-data-var total-created uint u0)
(define-data-var total-stx-volume uint u0)
(define-data-var emergency-active bool false)

;; Main escrow data structure
(define-map escrow-registry
  { id: uint }
  {
    creator: principal,
    buyer: principal,
    seller: principal,
    arbiter: principal,
    amount: uint,
    status: (string-ascii 16),
    created-at: uint,
    expires-at: (optional uint),
    buyer-confirmed: bool,
    seller-confirmed: bool,
    funded-amount: uint,
    dispute-reason: (optional (string-utf8 256)),
    last-activity: uint,
    metadata: (optional (string-utf8 128))
  }
)

;; Deposits tracking for audit trail
(define-map deposit-log
  { escrow-id: uint }
  { 
    depositor: principal, 
    amount: uint, 
    timestamp: uint,
    block-height: uint
  }
)

;; Arbiters registry with reputation system
(define-map arbiter-registry
  { arbiter: principal }
  {
    name: (string-utf8 64),
    fee-rate: uint,
    disputes-resolved: uint,
    disputes-won-buyer: uint,
    disputes-won-seller: uint,
    active: bool,
    registered-at: uint,
    last-activity: uint,
    reputation-score: uint
  }
)

;; Escrow participants for quick lookups
(define-map participant-registry
  { escrow-id: uint, participant: principal }
  { role: (string-ascii 16), joined-at: uint }
)

;; Transaction history for transparency
(define-map history-log
  { escrow-id: uint, sequence: uint }
  {
    action: (string-ascii 32),
    actor: principal,
    timestamp: uint,
    block-height: uint,
    details: (optional (string-utf8 256))
  }
)

;; Transaction sequence tracking
(define-map sequence-tracker
  { escrow-id: uint }
  { next-sequence: uint }
)

;; Helper functions for validation and calculations
(define-private (validate-amount (amount uint))
  (and (> amount u0) (>= amount MIN-ESCROW-AMOUNT))
)

(define-private (validate-principal (user principal))
  (not (is-eq user (as-contract tx-sender)))
)

(define-private (check-participant (user principal) (buyer principal) (seller principal))
  (or (is-eq user buyer) (is-eq user seller))
)

(define-private (check-paused)
  (var-get is-paused)
)

(define-private (check-emergency)
  (var-get emergency-active)
)

(define-private (calc-system-fee (amount uint))
  (/ (* amount (var-get system-fee)) PRECISION-SCALE)
)

(define-private (calc-arbiter-fee (amount uint) (fee-rate uint))
  (/ (* amount fee-rate) PRECISION-SCALE)
)

(define-private (check-expired (escrow-data (tuple (creator principal) (buyer principal) (seller principal) (arbiter principal) (amount uint) (status (string-ascii 16)) (created-at uint) (expires-at (optional uint)) (buyer-confirmed bool) (seller-confirmed bool) (funded-amount uint) (dispute-reason (optional (string-utf8 256))) (last-activity uint) (metadata (optional (string-utf8 128))))))
  (match (get expires-at escrow-data)
    expiry (> block-height expiry)
    false
  )
)

(define-private (validate-reason (reason (string-utf8 256)))
  (let ((reason-length (len reason)))
    (and 
      (>= reason-length MIN-REASON-LEN)
      (<= reason-length MAX-REASON-LEN)
    )
  )
)

;; Fixed log-transaction function to properly track sequence numbers
(define-private (log-transaction (escrow-id uint) (action (string-ascii 32)) (details (optional (string-utf8 256))))
  (let ((current-seq-data (default-to { next-sequence: u1 } (map-get? sequence-tracker { escrow-id: escrow-id })))
        (sequence (get next-sequence current-seq-data)))
    
    ;; Update sequence counter
    (map-set sequence-tracker
      { escrow-id: escrow-id }
      { next-sequence: (+ sequence u1) }
    )
    
    ;; Add transaction record
    (map-set history-log
      { escrow-id: escrow-id, sequence: sequence }
      {
        action: action,
        actor: tx-sender,
        timestamp: block-height,
        block-height: block-height,
        details: details
      }
    )
  )
)

;; Create escrow with enhanced validation
(define-public (new-escrow
  (buyer principal)
  (seller principal)
  (arbiter principal)
  (amount uint)
  (duration-blocks (optional uint))
  (metadata (optional (string-utf8 128))))
  
  (let ((escrow-id (var-get escrow-counter)))
    
    ;; Basic validations
    (asserts! (not (check-paused)) ERR-PAUSED)
    (asserts! (not (check-emergency)) ERR-PAUSED)
    (asserts! (validate-amount amount) ERR-BAD-PARAMS)
    (asserts! (validate-principal buyer) ERR-BAD-PARAMS)
    (asserts! (validate-principal seller) ERR-BAD-PARAMS)
    (asserts! (validate-principal arbiter) ERR-BAD-PARAMS)
    (asserts! (not (is-eq buyer seller)) ERR-BAD-PARAMS)
    (asserts! (not (is-eq buyer arbiter)) ERR-BAD-PARAMS)
    (asserts! (not (is-eq seller arbiter)) ERR-BAD-PARAMS)
    
    ;; Validate arbiter exists and is active
    (let ((arbiter-data (unwrap! (map-get? arbiter-registry { arbiter: arbiter }) ERR-MISSING)))
      (asserts! (get active arbiter-data) ERR-FORBIDDEN)
      
      ;; Validate duration if provided
      (match duration-blocks
        blocks (asserts! (and (> blocks u0) (<= blocks MAX-BLOCK-DURATION)) ERR-BAD-PARAMS)
        true
      )
      
      ;; Calculate expiration
      (let ((expiry (match duration-blocks
                      blocks (some (+ block-height blocks))
                      none)))
        
        ;; Create escrow record
        (map-set escrow-registry
          { id: escrow-id }
          {
            creator: tx-sender,
            buyer: buyer,
            seller: seller,
            arbiter: arbiter,
            amount: amount,
            status: "created",
            created-at: block-height,
            expires-at: expiry,
            buyer-confirmed: false,
            seller-confirmed: false,
            funded-amount: u0,
            dispute-reason: none,
            last-activity: block-height,
            metadata: metadata
          }
        )
        
        ;; Add participants
        (map-set participant-registry { escrow-id: escrow-id, participant: buyer } { role: "buyer", joined-at: block-height })
        (map-set participant-registry { escrow-id: escrow-id, participant: seller } { role: "seller", joined-at: block-height })
        (map-set participant-registry { escrow-id: escrow-id, participant: arbiter } { role: "arbiter", joined-at: block-height })
        
        ;; Add transaction record
        (log-transaction escrow-id "created" metadata)
        
        ;; Update counters
        (var-set escrow-counter (+ escrow-id u1))
        (var-set total-created (+ (var-get total-created) u1))
        
        (ok escrow-id)
      )
    )
  )
)

;; Register as arbiter with enhanced profile
(define-public (join-arbiters (name (string-utf8 64)) (fee-rate uint))
  (begin
    (asserts! (not (check-paused)) ERR-PAUSED)
    (asserts! (<= fee-rate MAX-FEE-PERCENT) ERR-BAD-PARAMS)
    (asserts! (> (len name) u0) ERR-BAD-PARAMS)
    (asserts! (<= (len name) MAX-NAME-LEN) ERR-BAD-PARAMS)
    (asserts! (is-none (map-get? arbiter-registry { arbiter: tx-sender })) ERR-DUPLICATE)
    (asserts! (validate-principal tx-sender) ERR-BAD-PARAMS)
    
    (map-set arbiter-registry
      { arbiter: tx-sender }
      {
        name: name,
        fee-rate: fee-rate,
        disputes-resolved: u0,
        disputes-won-buyer: u0,
        disputes-won-seller: u0,
        active: true,
        registered-at: block-height,
        last-activity: block-height,
        reputation-score: u5000  ;; Start with neutral reputation (50%)
      }
    )
    
    (ok true)
  )
)

;; Update arbiter profile
(define-public (update-profile (name (optional (string-utf8 64))) (fee-rate (optional uint)))
  (let ((arbiter-data (unwrap! (map-get? arbiter-registry { arbiter: tx-sender }) ERR-MISSING)))
    
    ;; Validate new fee rate if provided
    (match fee-rate
      new-rate (asserts! (<= new-rate MAX-FEE-PERCENT) ERR-BAD-PARAMS)
      true
    )
    
    ;; Validate new name if provided
    (match name
      new-name (begin
        (asserts! (> (len new-name) u0) ERR-BAD-PARAMS)
        (asserts! (<= (len new-name) MAX-NAME-LEN) ERR-BAD-PARAMS)
      )
      true
    )
    
    (map-set arbiter-registry
      { arbiter: tx-sender }
      (merge arbiter-data {
        name: (default-to (get name arbiter-data) name),
        fee-rate: (default-to (get fee-rate arbiter-data) fee-rate),
        last-activity: block-height
      })
    )
    
    (ok true)
  )
)

;; Toggle arbiter status
(define-public (toggle-status)
  (let ((arbiter-data (unwrap! (map-get? arbiter-registry { arbiter: tx-sender }) ERR-MISSING)))
    (map-set arbiter-registry
      { arbiter: tx-sender }
      (merge arbiter-data { 
        active: (not (get active arbiter-data)),
        last-activity: block-height
      })
    )
    (ok true)
  )
)

;; Fund escrow with STX
(define-public (deposit-funds (escrow-id uint))
  (let ((escrow-data (unwrap! (map-get? escrow-registry { id: escrow-id }) ERR-MISSING)))
    
    ;; Validations
    (asserts! (not (check-paused)) ERR-PAUSED)
    (asserts! (is-eq (get status escrow-data) "created") ERR-BAD-STATE)
    (asserts! (check-participant tx-sender (get buyer escrow-data) (get seller escrow-data)) ERR-FORBIDDEN)
    (asserts! (is-eq (get funded-amount escrow-data) u0) ERR-DUPLICATE)
    (asserts! (not (check-expired escrow-data)) ERR-TIMEOUT)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? (get amount escrow-data) tx-sender (as-contract tx-sender)))
    
    ;; Record deposit
    (map-set deposit-log
      { escrow-id: escrow-id }
      { 
        depositor: tx-sender, 
        amount: (get amount escrow-data), 
        timestamp: block-height,
        block-height: block-height
      }
    )
    
    ;; Update escrow status
    (map-set escrow-registry
      { id: escrow-id }
      (merge escrow-data { 
        status: "funded", 
        funded-amount: (get amount escrow-data),
        last-activity: block-height
      })
    )
    
    ;; Add transaction record
    (log-transaction escrow-id "funded" none)
    
    ;; Update total volume
    (var-set total-stx-volume (+ (var-get total-stx-volume) (get amount escrow-data)))
    
    (ok true)
  )
)

;; Confirm completion by buyer or seller
(define-public (mark-complete (escrow-id uint))
  (let ((escrow-data (unwrap! (map-get? escrow-registry { id: escrow-id }) ERR-MISSING)))
    
    ;; Validations
    (asserts! (not (check-paused)) ERR-PAUSED)
    (asserts! (is-eq (get status escrow-data) "funded") ERR-BAD-STATE)
    (asserts! (check-participant tx-sender (get buyer escrow-data) (get seller escrow-data)) ERR-FORBIDDEN)
    (asserts! (not (check-expired escrow-data)) ERR-TIMEOUT)
    
    ;; Update confirmation status
    (let ((updated-escrow 
            (if (is-eq tx-sender (get buyer escrow-data))
                (merge escrow-data { buyer-confirmed: true, last-activity: block-height })
                (merge escrow-data { seller-confirmed: true, last-activity: block-height }))))
      
      (map-set escrow-registry { id: escrow-id } updated-escrow)
      
      ;; Add transaction record
      (log-transaction escrow-id "confirmed" none)
      
      ;; Check if both confirmed and release funds
      (if (and (get buyer-confirmed updated-escrow) (get seller-confirmed updated-escrow))
          (begin
            (map-set escrow-registry { id: escrow-id } (merge updated-escrow { status: "completed" }))
            (try! (payout-seller escrow-id))
            (ok true)
          )
          (ok true)
      )
    )
  )
)

;; Release funds to seller (private function)
(define-private (payout-seller (escrow-id uint))
  (let ((escrow-data (unwrap! (map-get? escrow-registry { id: escrow-id }) ERR-MISSING))
        (arbiter-data (unwrap! (map-get? arbiter-registry { arbiter: (get arbiter escrow-data) }) ERR-MISSING)))
    
    (let ((total-amount (get funded-amount escrow-data))
          (protocol-fee-amt (calc-system-fee total-amount))
          (arbiter-fee-amt (calc-arbiter-fee total-amount (get fee-rate arbiter-data)))
          (seller-amount (- total-amount protocol-fee-amt arbiter-fee-amt)))
      
      ;; Ensure we have enough funds
      (asserts! (>= total-amount (+ protocol-fee-amt arbiter-fee-amt)) ERR-LOW-BALANCE)
      
      ;; Transfer protocol fee if > 0
      (if (> protocol-fee-amt u0)
          (try! (as-contract (stx-transfer? protocol-fee-amt tx-sender (var-get fee-collector))))
          true
      )
      
      ;; Transfer arbiter fee if > 0
      (if (> arbiter-fee-amt u0)
          (try! (as-contract (stx-transfer? arbiter-fee-amt tx-sender (get arbiter escrow-data))))
          true
      )
      
      ;; Transfer remaining to seller if > 0
      (if (> seller-amount u0)
          (try! (as-contract (stx-transfer? seller-amount tx-sender (get seller escrow-data))))
          true
      )
      
      ;; Add transaction record
      (log-transaction escrow-id "completed" none)
      
      (ok true)
    )
  )
)

;; File dispute with detailed reason
(define-public (raise-dispute (escrow-id uint) (reason (string-utf8 256)))
  (let ((escrow-data (unwrap! (map-get? escrow-registry { id: escrow-id }) ERR-MISSING)))
    
    ;; Validations
    (asserts! (not (check-paused)) ERR-PAUSED)
    (asserts! (is-eq (get status escrow-data) "funded") ERR-BAD-STATE)
    (asserts! (check-participant tx-sender (get buyer escrow-data) (get seller escrow-data)) ERR-FORBIDDEN)
    (asserts! (validate-reason reason) ERR-BAD-PARAMS)
    (asserts! (not (check-expired escrow-data)) ERR-TIMEOUT)
    
    ;; Update escrow with dispute
    (map-set escrow-registry
      { id: escrow-id }
      (merge escrow-data { 
        status: "disputed", 
        dispute-reason: (some reason),
        last-activity: block-height
      })
    )
    
    ;; Add transaction record
    (log-transaction escrow-id "disputed" (some reason))
    
    (ok true)
  )
)

;; Resolve dispute (arbiter only) with percentage-based distribution
(define-public (settle-dispute (escrow-id uint) (buyer-percentage uint))
  (let ((escrow-data (unwrap! (map-get? escrow-registry { id: escrow-id }) ERR-MISSING))
        (arbiter-data (unwrap! (map-get? arbiter-registry { arbiter: tx-sender }) ERR-MISSING)))
    
    ;; Validations
    (asserts! (not (check-paused)) ERR-PAUSED)
    (asserts! (is-eq tx-sender (get arbiter escrow-data)) ERR-FORBIDDEN)
    (asserts! (is-eq (get status escrow-data) "disputed") ERR-BAD-STATE)
    (asserts! (<= buyer-percentage PRECISION-SCALE) ERR-BAD-PERCENT)
    
    ;; Calculate distribution
    (let ((total-amount (get funded-amount escrow-data))
          (protocol-fee-amt (calc-system-fee total-amount))
          (arbiter-fee-amt (calc-arbiter-fee total-amount (get fee-rate arbiter-data)))
          (remaining-amount (- total-amount protocol-fee-amt arbiter-fee-amt))
          (buyer-amount (/ (* remaining-amount buyer-percentage) PRECISION-SCALE))
          (seller-amount (- remaining-amount buyer-amount)))
      
      ;; Ensure valid amounts
      (asserts! (>= total-amount (+ protocol-fee-amt arbiter-fee-amt)) ERR-LOW-BALANCE)
      
      ;; Distribute funds
      ;; Protocol fee
      (if (> protocol-fee-amt u0)
          (try! (as-contract (stx-transfer? protocol-fee-amt tx-sender (var-get fee-collector))))
          true
      )
      
      ;; Arbiter fee
      (if (> arbiter-fee-amt u0)
          (try! (as-contract (stx-transfer? arbiter-fee-amt tx-sender tx-sender)))
          true
      )
      
      ;; Buyer share
      (if (> buyer-amount u0)
          (try! (as-contract (stx-transfer? buyer-amount tx-sender (get buyer escrow-data))))
          true
      )
      
      ;; Seller share  
      (if (> seller-amount u0)
          (try! (as-contract (stx-transfer? seller-amount tx-sender (get seller escrow-data))))
          true
      )
      
      ;; Update escrow status
      (map-set escrow-registry { id: escrow-id } (merge escrow-data { status: "resolved", last-activity: block-height }))
      
      ;; Update arbiter stats
      (let ((disputes-won-buyer (if (> buyer-percentage u5000) (+ (get disputes-won-buyer arbiter-data) u1) (get disputes-won-buyer arbiter-data)))
            (disputes-won-seller (if (<= buyer-percentage u5000) (+ (get disputes-won-seller arbiter-data) u1) (get disputes-won-seller arbiter-data))))
        
        (map-set arbiter-registry 
          { arbiter: tx-sender }
          (merge arbiter-data { 
            disputes-resolved: (+ (get disputes-resolved arbiter-data) u1),
            disputes-won-buyer: disputes-won-buyer,
            disputes-won-seller: disputes-won-seller,
            last-activity: block-height
          })
        )
      )
      
      ;; Add transaction record
      (log-transaction escrow-id "resolved" none)
      
      (ok true)
    )
  )
)

;; Refund escrow (if expired or unfunded cancellation)
(define-public (process-refund (escrow-id uint))
  (let ((escrow-data (unwrap! (map-get? escrow-registry { id: escrow-id }) ERR-MISSING)))
    
    ;; Check refund conditions
    (let ((is-expired (check-expired escrow-data))
          (is-unfunded (is-eq (get status escrow-data) "created"))
          (is-creator (is-eq tx-sender (get creator escrow-data))))
      
      (asserts! (or is-expired (and is-unfunded is-creator)) ERR-BAD-STATE)
      
      ;; If funded, refund the depositor
      (if (> (get funded-amount escrow-data) u0)
          (let ((deposit-data (unwrap! (map-get? deposit-log { escrow-id: escrow-id }) ERR-MISSING)))
            (try! (as-contract (stx-transfer? (get amount deposit-data) tx-sender (get depositor deposit-data))))
          )
          true
      )
      
      ;; Update status
      (map-set escrow-registry { id: escrow-id } (merge escrow-data { status: "refunded", last-activity: block-height }))
      
      ;; Add transaction record
      (log-transaction escrow-id "refunded" none)
      
      (ok true)
    )
  )
)

;; Emergency functions (contract owner only)
(define-public (trigger-emergency)
  (begin
    (asserts! (is-eq tx-sender SYSTEM-OWNER) ERR-FORBIDDEN)
    (var-set emergency-active true)
    (var-set is-paused true)
    (ok true)
  )
)

(define-public (clear-emergency)
  (begin
    (asserts! (is-eq tx-sender SYSTEM-OWNER) ERR-FORBIDDEN)
    (var-set emergency-active false)
    (var-set is-paused false)
    (ok true)
  )
)

;; Admin functions
(define-public (set-paused)
  (begin
    (asserts! (is-eq tx-sender SYSTEM-OWNER) ERR-FORBIDDEN)
    (var-set is-paused true)
    (ok true)
  )
)

(define-public (clear-paused)
  (begin
    (asserts! (is-eq tx-sender SYSTEM-OWNER) ERR-FORBIDDEN)
    (asserts! (not (check-emergency)) ERR-PAUSED)
    (var-set is-paused false)
    (ok true)
  )
)

(define-public (set-system-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender SYSTEM-OWNER) ERR-FORBIDDEN)
    (asserts! (<= new-fee MAX-PROTOCOL-PERCENT) ERR-BAD-PARAMS)
    (var-set system-fee new-fee)
    (ok true)
  )
)

(define-public (set-fee-collector (new-recipient principal))
  (begin
    (asserts! (is-eq tx-sender SYSTEM-OWNER) ERR-FORBIDDEN)
    (asserts! (validate-principal new-recipient) ERR-BAD-PARAMS)
    (var-set fee-collector new-recipient)
    (ok true)
  )
)

;; Read-only functions for querying contract state
(define-read-only (fetch-escrow (escrow-id uint))
  (map-get? escrow-registry { id: escrow-id })
)

(define-read-only (fetch-arbiter (arbiter principal))
  (map-get? arbiter-registry { arbiter: arbiter })
)

(define-read-only (fetch-deposit (escrow-id uint))
  (map-get? deposit-log { escrow-id: escrow-id })
)

(define-read-only (fetch-role (escrow-id uint) (participant principal))
  (map-get? participant-registry { escrow-id: escrow-id, participant: participant })
)

(define-read-only (fetch-history (escrow-id uint) (sequence uint))
  (map-get? history-log { escrow-id: escrow-id, sequence: sequence })
)

(define-read-only (fetch-info)
  {
    paused: (var-get is-paused),
    emergency-mode: (var-get emergency-active),
    protocol-fee: (var-get system-fee),
    fee-recipient: (var-get fee-collector),
    next-escrow-id: (var-get escrow-counter),
    total-escrows-created: (var-get total-created),
    total-volume: (var-get total-stx-volume),
    owner: SYSTEM-OWNER
  }
)

(define-read-only (fetch-system-fee)
  (var-get system-fee)
)

(define-read-only (fetch-counter)
  (var-get escrow-counter)
)

(define-read-only (fetch-stats)
  {
    total-escrows: (var-get total-created),
    total-volume: (var-get total-stx-volume),
    protocol-fee-rate: (var-get system-fee),
    is-paused: (var-get is-paused),
    is-emergency: (var-get emergency-active)
  }
)
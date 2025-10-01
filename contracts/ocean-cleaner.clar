;; Ocean Cleaner Smart Contract
;; Track ocean plastic collection locations and quantities, verify cleanup activities through GPS and imaging,
;; reward collectors with tradeable tokens, manage supply chain for recycled products, and measure environmental impact

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u1))
(define-constant ERR_LOCATION_NOT_FOUND (err u2))
(define-constant ERR_INVALID_AMOUNT (err u3))
(define-constant ERR_CLEANUP_NOT_FOUND (err u4))
(define-constant ERR_ALREADY_VERIFIED (err u5))
(define-constant ERR_INSUFFICIENT_BALANCE (err u6))
(define-constant ERR_COLLECTOR_NOT_FOUND (err u7))
(define-constant ERR_PARTNER_NOT_FOUND (err u8))
(define-constant TOKENS_PER_KG u100) ;; 100 tokens per kilogram of plastic
(define-constant PRIORITY_LOCATION_MULTIPLIER u150) ;; 1.5x multiplier for priority locations

;; Data Variables
(define-data-var location-counter uint u0)
(define-data-var cleanup-counter uint u0)
(define-data-var total-plastic-collected uint u0)
(define-data-var total-tokens-distributed uint u0)
(define-data-var collector-counter uint u0)
(define-data-var partner-counter uint u0)

;; Data Maps
(define-map cleanup-locations
  { location-id: uint }
  {
    name: (string-ascii 100),
    latitude: (string-ascii 20),
    longitude: (string-ascii 20),
    is-priority: bool,
    total-collected: uint,
    active: bool,
    registered-by: principal,
    created-at: uint
  }
)

(define-map cleanup-activities
  { activity-id: uint }
  {
    collector: principal,
    location-id: uint,
    plastic-amount: uint, ;; in grams
    image-hash: (string-ascii 64),
    gps-coordinates: (string-ascii 50),
    timestamp: uint,
    verified: bool,
    verifier: (optional principal),
    tokens-earned: uint,
    processed: bool
  }
)

(define-map registered-collectors
  { collector: principal }
  {
    name: (string-ascii 50),
    total-collected: uint,
    total-tokens-earned: uint,
    activities-count: uint,
    registration-date: uint,
    active: bool
  }
)

(define-map collector-balances
  { collector: principal }
  { balance: uint }
)

(define-map recycling-partners
  { partner: principal }
  {
    company-name: (string-ascii 100),
    verified: bool,
    products-count: uint,
    tokens-accepted: uint,
    registration-date: uint
  }
)

(define-map recycled-products
  { product-id: uint }
  {
    partner: principal,
    name: (string-ascii 100),
    description: (string-ascii 200),
    token-price: uint,
    plastic-source-ids: (list 10 uint), ;; List of cleanup activity IDs
    available: bool,
    created-at: uint
  }
)

(define-map environmental-impact
  { location-id: uint }
  {
    wildlife-protected: uint,
    area-cleaned-sqm: uint,
    carbon-impact-kg: uint,
    cleanup-frequency: uint,
    last-updated: uint
  }
)

;; Public Functions

;; Register a new cleanup location
(define-public (register-cleanup-location (name (string-ascii 100)) (latitude (string-ascii 20)) (longitude (string-ascii 20)) (is-priority bool))
  (let
    (
      (location-id (+ (var-get location-counter) u1))
    )
    (map-set cleanup-locations
      { location-id: location-id }
      {
        name: name,
        latitude: latitude,
        longitude: longitude,
        is-priority: is-priority,
        total-collected: u0,
        active: true,
        registered-by: tx-sender,
        created-at: block-height
      }
    )
    (var-set location-counter location-id)
    (ok location-id)
  )
)

;; Register as a collector
(define-public (register-collector (name (string-ascii 50)))
  (begin
    (map-set registered-collectors
      { collector: tx-sender }
      {
        name: name,
        total-collected: u0,
        total-tokens-earned: u0,
        activities-count: u0,
        registration-date: block-height,
        active: true
      }
    )
    (map-set collector-balances
      { collector: tx-sender }
      { balance: u0 }
    )
    (var-set collector-counter (+ (var-get collector-counter) u1))
    (ok true)
  )
)

;; Submit cleanup activity for verification
(define-public (submit-cleanup-activity (location-id uint) (plastic-amount uint) (image-hash (string-ascii 64)) (gps-coordinates (string-ascii 50)))
  (let
    (
      (activity-id (+ (var-get cleanup-counter) u1))
      (location-data (map-get? cleanup-locations { location-id: location-id }))
      (collector-data (map-get? registered-collectors { collector: tx-sender }))
    )
    (asserts! (is-some location-data) ERR_LOCATION_NOT_FOUND)
    (asserts! (is-some collector-data) ERR_COLLECTOR_NOT_FOUND)
    (asserts! (> plastic-amount u0) ERR_INVALID_AMOUNT)
    
    (map-set cleanup-activities
      { activity-id: activity-id }
      {
        collector: tx-sender,
        location-id: location-id,
        plastic-amount: plastic-amount,
        image-hash: image-hash,
        gps-coordinates: gps-coordinates,
        timestamp: block-height,
        verified: false,
        verifier: none,
        tokens-earned: u0,
        processed: false
      }
    )
    (var-set cleanup-counter activity-id)
    (ok activity-id)
  )
)

;; Verify cleanup activity (admin only)
(define-public (verify-cleanup (activity-id uint))
  (let
    (
      (activity-data (unwrap! (map-get? cleanup-activities { activity-id: activity-id }) ERR_CLEANUP_NOT_FOUND))
      (location-data (unwrap! (map-get? cleanup-locations { location-id: (get location-id activity-data) }) ERR_LOCATION_NOT_FOUND))
      (collector (get collector activity-data))
      (plastic-amount (get plastic-amount activity-data))
      (is-priority (get is-priority location-data))
      (base-tokens (/ (* plastic-amount TOKENS_PER_KG) u1000)) ;; Convert grams to kg
      (tokens-earned (if is-priority
                      (/ (* base-tokens PRIORITY_LOCATION_MULTIPLIER) u100)
                      base-tokens))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (get verified activity-data)) ERR_ALREADY_VERIFIED)
    
    ;; Update activity
    (map-set cleanup-activities
      { activity-id: activity-id }
      (merge activity-data {
        verified: true,
        verifier: (some tx-sender),
        tokens-earned: tokens-earned,
        processed: true
      })
    )
    
    ;; Distribute tokens to collector
    (unwrap! (distribute-rewards collector tokens-earned) ERR_INSUFFICIENT_BALANCE)
    
    ;; Update location statistics
    (map-set cleanup-locations
      { location-id: (get location-id activity-data) }
      (merge location-data {
        total-collected: (+ (get total-collected location-data) plastic-amount)
      })
    )
    
    ;; Update global statistics
    (var-set total-plastic-collected (+ (var-get total-plastic-collected) plastic-amount))
    (var-set total-tokens-distributed (+ (var-get total-tokens-distributed) tokens-earned))
    
    (ok tokens-earned)
  )
)

;; Register as recycling partner
(define-public (register-recycling-partner (company-name (string-ascii 100)))
  (begin
    (map-set recycling-partners
      { partner: tx-sender }
      {
        company-name: company-name,
        verified: false,
        products-count: u0,
        tokens-accepted: u0,
        registration-date: block-height
      }
    )
    (var-set partner-counter (+ (var-get partner-counter) u1))
    (ok true)
  )
)

;; Trade tokens for recycled product (simplified)
(define-public (trade-tokens-for-product (product-id uint))
  (let
    (
      (product-data (unwrap! (map-get? recycled-products { product-id: product-id }) ERR_CLEANUP_NOT_FOUND))
      (collector-balance (default-to { balance: u0 } (map-get? collector-balances { collector: tx-sender })))
      (token-price (get token-price product-data))
    )
    (asserts! (>= (get balance collector-balance) token-price) ERR_INSUFFICIENT_BALANCE)
    (asserts! (get available product-data) ERR_CLEANUP_NOT_FOUND)
    
    ;; Deduct tokens from collector
    (map-set collector-balances
      { collector: tx-sender }
      { balance: (- (get balance collector-balance) token-price) }
    )
    
    ;; Update partner statistics
    (let
      (
        (partner-data (unwrap! (map-get? recycling-partners { partner: (get partner product-data) }) ERR_PARTNER_NOT_FOUND))
      )
      (map-set recycling-partners
        { partner: (get partner product-data) }
        (merge partner-data {
          tokens-accepted: (+ (get tokens-accepted partner-data) token-price)
        })
      )
    )
    
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-cleanup-location (location-id uint))
  (map-get? cleanup-locations { location-id: location-id })
)

(define-read-only (get-cleanup-activity (activity-id uint))
  (map-get? cleanup-activities { activity-id: activity-id })
)

(define-read-only (get-collector-info (collector principal))
  (map-get? registered-collectors { collector: collector })
)

(define-read-only (get-collector-balance (collector principal))
  (default-to { balance: u0 } (map-get? collector-balances { collector: collector }))
)

(define-read-only (get-recycling-partner (partner principal))
  (map-get? recycling-partners { partner: partner })
)

(define-read-only (get-total-plastic-collected)
  (var-get total-plastic-collected)
)

(define-read-only (get-total-tokens-distributed)
  (var-get total-tokens-distributed)
)

(define-read-only (get-platform-statistics)
  {
    locations-count: (var-get location-counter),
    cleanup-activities: (var-get cleanup-counter),
    total-plastic-kg: (/ (var-get total-plastic-collected) u1000),
    total-tokens: (var-get total-tokens-distributed),
    registered-collectors: (var-get collector-counter),
    recycling-partners: (var-get partner-counter)
  }
)

;; Private functions

(define-private (distribute-rewards (collector principal) (tokens uint))
  (let
    (
      (current-balance (default-to { balance: u0 } (map-get? collector-balances { collector: collector })))
      (collector-data (unwrap! (map-get? registered-collectors { collector: collector }) ERR_COLLECTOR_NOT_FOUND))
    )
    ;; Update collector balance
    (map-set collector-balances
      { collector: collector }
      { balance: (+ (get balance current-balance) tokens) }
    )
    
    ;; Update collector statistics
    (map-set registered-collectors
      { collector: collector }
      (merge collector-data {
        total-tokens-earned: (+ (get total-tokens-earned collector-data) tokens),
        activities-count: (+ (get activities-count collector-data) u1)
      })
    )
    
    (ok true)
  )
)

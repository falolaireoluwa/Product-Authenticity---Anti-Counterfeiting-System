;; Resale Market Contract
;; Facilitates legitimate resale transactions and prevents fraud

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u500))
(define-constant ERR-PRODUCT-NOT-FOUND (err u501))
(define-constant ERR-LISTING-NOT-FOUND (err u502))
(define-constant ERR-INVALID-PRICE (err u503))
(define-constant ERR-LISTING-EXPIRED (err u504))
(define-constant ERR-INVALID-INPUT (err u505))
(define-constant ERR-STOLEN-PRODUCT (err u506))
(define-constant ERR-INSUFFICIENT-FUNDS (err u507))

;; Listing status constants
(define-constant LISTING-ACTIVE u1)
(define-constant LISTING-SOLD u2)
(define-constant LISTING-CANCELLED u3)
(define-constant LISTING-EXPIRED u4)

;; Data Variables
(define-data-var next-listing-id uint u1)
(define-data-var next-transaction-id uint u1)
(define-data-var platform-fee-percentage uint u250) ;; 2.5%

;; Data Maps
(define-map product-listings
  { listing-id: uint }
  {
    product-id: uint,
    seller: principal,
    price: uint,
    currency: (string-ascii 10), ;; "STX", "USD", etc.
    listing-date: uint,
    expiry-date: uint,
    status: uint,
    description: (string-ascii 500),
    condition: (string-ascii 50), ;; "new", "like-new", "good", "fair", "poor"
    images: (optional (string-ascii 200)) ;; URLs or hashes
  }
)

(define-map resale-transactions
  { transaction-id: uint }
  {
    listing-id: uint,
    product-id: uint,
    seller: principal,
    buyer: principal,
    sale-price: uint,
    platform-fee: uint,
    transaction-date: uint,
    payment-method: (string-ascii 30),
    shipping-address: (optional (string-ascii 200)),
    is-completed: bool
  }
)

(define-map ownership-provenance
  { product-id: uint, owner-sequence: uint }
  {
    owner: principal,
    acquisition-date: uint,
    acquisition-method: (string-ascii 30), ;; "purchase", "gift", "inheritance"
    purchase-price: (optional uint),
    verification-status: bool,
    ownership-duration: uint
  }
)

(define-map stolen-products
  { product-id: uint }
  {
    reported-by: principal,
    reported-at: uint,
    police-report-number: (optional (string-ascii 50)),
    description: (string-ascii 300),
    is-verified: bool,
    recovered: bool
  }
)

(define-map authorized-marketplaces
  { marketplace: principal }
  {
    platform-name: (string-ascii 100),
    verification-level: uint,
    is-active: bool,
    fee-structure: uint
  }
)

;; Private Functions

(define-private (is-contract-owner (caller principal))
  (is-eq caller CONTRACT-OWNER)
)

(define-private (is-product-stolen (product-id uint))
  (match (map-get? stolen-products { product-id: product-id })
    stolen-data (and (get is-verified stolen-data) (not (get recovered stolen-data)))
    false
  )
)

(define-private (calculate-platform-fee (price uint))
  (/ (* price (var-get platform-fee-percentage)) u10000)
)

(define-private (is-listing-active (listing-id uint))
  (match (map-get? product-listings { listing-id: listing-id })
    listing-data
      (and
        (is-eq (get status listing-data) LISTING-ACTIVE)
        (<= block-height (get expiry-date listing-data))
      )
    false
  )
)

;; Public Functions

;; Create product listing
(define-public (create-listing
  (product-id uint)
  (price uint)
  (currency (string-ascii 10))
  (expiry-blocks uint)
  (description (string-ascii 500))
  (condition (string-ascii 50))
  (images (optional (string-ascii 200)))
)
  (let (
    (caller tx-sender)
    (listing-id (var-get next-listing-id))
    (expiry-date (+ block-height expiry-blocks))
  )
    (asserts! (> product-id u0) ERR-INVALID-INPUT)
    (asserts! (> price u0) ERR-INVALID-PRICE)
    (asserts! (> (len currency) u0) ERR-INVALID-INPUT)
    (asserts! (> expiry-blocks u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    (asserts! (> (len condition) u0) ERR-INVALID-INPUT)
    (asserts! (not (is-product-stolen product-id)) ERR-STOLEN-PRODUCT)

    (map-set product-listings
      { listing-id: listing-id }
      {
        product-id: product-id,
        seller: caller,
        price: price,
        currency: currency,
        listing-date: block-height,
        expiry-date: expiry-date,
        status: LISTING-ACTIVE,
        description: description,
        condition: condition,
        images: images
      }
    )

    (var-set next-listing-id (+ listing-id u1))
    (ok listing-id)
  )
)

;; Purchase product from listing
(define-public (purchase-product
  (listing-id uint)
  (payment-method (string-ascii 30))
  (shipping-address (optional (string-ascii 200)))
)
  (let (
    (caller tx-sender)
    (transaction-id (var-get next-transaction-id))
  )
    (match (map-get? product-listings { listing-id: listing-id })
      listing-data
        (let (
          (sale-price (get price listing-data))
          (platform-fee (calculate-platform-fee sale-price))
          (product-id (get product-id listing-data))
        )
          (asserts! (is-listing-active listing-id) ERR-LISTING-EXPIRED)
          (asserts! (not (is-eq caller (get seller listing-data))) ERR-NOT-AUTHORIZED)
          (asserts! (not (is-product-stolen product-id)) ERR-STOLEN-PRODUCT)

          ;; Update listing status
          (map-set product-listings
            { listing-id: listing-id }
            (merge listing-data { status: LISTING-SOLD })
          )

          ;; Record transaction
          (map-set resale-transactions
            { transaction-id: transaction-id }
            {
              listing-id: listing-id,
              product-id: product-id,
              seller: (get seller listing-data),
              buyer: caller,
              sale-price: sale-price,
              platform-fee: platform-fee,
              transaction-date: block-height,
              payment-method: payment-method,
              shipping-address: shipping-address,
              is-completed: false
            }
          )

          (var-set next-transaction-id (+ transaction-id u1))
          (ok transaction-id)
        )
      ERR-LISTING-NOT-FOUND
    )
  )
)

;; Record ownership provenance
(define-public (record-ownership
  (product-id uint)
  (owner-sequence uint)
  (acquisition-method (string-ascii 30))
  (purchase-price (optional uint))
)
  (let ((caller tx-sender))
    (asserts! (> product-id u0) ERR-INVALID-INPUT)
    (asserts! (> (len acquisition-method) u0) ERR-INVALID-INPUT)

    (ok (map-set ownership-provenance
      { product-id: product-id, owner-sequence: owner-sequence }
      {
        owner: caller,
        acquisition-date: block-height,
        acquisition-method: acquisition-method,
        purchase-price: purchase-price,
        verification-status: true,
        ownership-duration: u0
      }
    ))
  )
)

;; Report stolen product
(define-public (report-stolen-product
  (product-id uint)
  (police-report-number (optional (string-ascii 50)))
  (description (string-ascii 300))
)
  (let ((caller tx-sender))
    (asserts! (> product-id u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)

    (ok (map-set stolen-products
      { product-id: product-id }
      {
        reported-by: caller,
        reported-at: block-height,
        police-report-number: police-report-number,
        description: description,
        is-verified: false,
        recovered: false
      }
    ))
  )
)

;; Verify stolen product report (contract owner only)
(define-public (verify-stolen-report (product-id uint))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (match (map-get? stolen-products { product-id: product-id })
      stolen-data
        (ok (map-set stolen-products
          { product-id: product-id }
          (merge stolen-data { is-verified: true })
        ))
      ERR-PRODUCT-NOT-FOUND
    )
  )
)

;; Cancel listing
(define-public (cancel-listing (listing-id uint))
  (let ((caller tx-sender))
    (match (map-get? product-listings { listing-id: listing-id })
      listing-data
        (begin
          (asserts! (is-eq caller (get seller listing-data)) ERR-NOT-AUTHORIZED)
          (asserts! (is-eq (get status listing-data) LISTING-ACTIVE) ERR-LISTING-EXPIRED)

          (ok (map-set product-listings
            { listing-id: listing-id }
            (merge listing-data { status: LISTING-CANCELLED })
          ))
        )
      ERR-LISTING-NOT-FOUND
    )
  )
)

;; Complete transaction
(define-public (complete-transaction (transaction-id uint))
  (let ((caller tx-sender))
    (match (map-get? resale-transactions { transaction-id: transaction-id })
      transaction-data
        (begin
          (asserts! (or
            (is-eq caller (get seller transaction-data))
            (is-eq caller (get buyer transaction-data))
          ) ERR-NOT-AUTHORIZED)

          (ok (map-set resale-transactions
            { transaction-id: transaction-id }
            (merge transaction-data { is-completed: true })
          ))
        )
      ERR-PRODUCT-NOT-FOUND
    )
  )
)

;; Read-only Functions

;; Get listing details
(define-read-only (get-listing-details (listing-id uint))
  (map-get? product-listings { listing-id: listing-id })
)

;; Get transaction details
(define-read-only (get-transaction-details (transaction-id uint))
  (map-get? resale-transactions { transaction-id: transaction-id })
)

;; Get ownership provenance
(define-read-only (get-ownership-history (product-id uint) (sequence uint))
  (map-get? ownership-provenance { product-id: product-id, owner-sequence: sequence })
)

;; Check if product is stolen
(define-read-only (is-stolen-product (product-id uint))
  (is-product-stolen product-id)
)

;; Get stolen product report
(define-read-only (get-stolen-report (product-id uint))
  (map-get? stolen-products { product-id: product-id })
)

;; Verify ownership legitimacy
(define-read-only (verify-ownership-legitimacy (product-id uint) (claimed-owner principal))
  ;; Simplified verification - would check full ownership chain
  (not (is-product-stolen product-id))
)

;; Get current platform fee
(define-read-only (get-platform-fee-percentage)
  (var-get platform-fee-percentage)
)

;; Calculate total cost including fees
(define-read-only (calculate-total-cost (price uint))
  (+ price (calculate-platform-fee price))
)

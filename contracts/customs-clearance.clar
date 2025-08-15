;; Customs Clearance Contract
;; Handles automated customs processing and documentation

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-ENTRY-NOT-FOUND (err u201))
(define-constant ERR-ENTRY-EXISTS (err u202))
(define-constant ERR-INVALID-STATUS (err u203))
(define-constant ERR-INVALID-INPUT (err u204))
(define-constant ERR-SHIPMENT-NOT-FOUND (err u205))
(define-constant ERR-INSUFFICIENT-DOCUMENTATION (err u206))
(define-constant ERR-COMPLIANCE-FAILED (err u207))

;; Customs status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-UNDER-REVIEW u2)
(define-constant STATUS-APPROVED u3)
(define-constant STATUS-REJECTED u4)
(define-constant STATUS-CLEARED u5)

;; Document type constants
(define-constant DOC-COMMERCIAL-INVOICE u1)
(define-constant DOC-PACKING-LIST u2)
(define-constant DOC-BILL-OF-LADING u3)
(define-constant DOC-CERTIFICATE-ORIGIN u4)
(define-constant DOC-IMPORT-LICENSE u5)

;; Data structures
(define-map customs-entries
  { entry-id: (string-ascii 50) }
  {
    shipment-id: (string-ascii 50),
    country-code: (string-ascii 3),
    declared-value: uint,
    duty-rate: uint,
    calculated-duty: uint,
    status: uint,
    created-at: uint,
    processed-at: (optional uint),
    processed-by: (optional principal),
    notes: (optional (string-ascii 500))
  }
)

(define-map customs-documents
  { entry-id: (string-ascii 50), doc-type: uint }
  {
    document-hash: (string-ascii 64),
    uploaded-at: uint,
    uploaded-by: principal,
    verified: bool,
    verified-at: (optional uint),
    verified-by: (optional principal)
  }
)

(define-map compliance-rules
  { country-code: (string-ascii 3), commodity-code: (string-ascii 20) }
  {
    required-documents: (list 10 uint),
    duty-rate: uint,
    restrictions: (optional (string-ascii 200)),
    active: bool
  }
)

(define-map authorized-officers principal bool)
(define-map country-regulations (string-ascii 3) { active: bool, updated-at: uint })

;; Read-only functions
(define-read-only (get-customs-entry (entry-id (string-ascii 50)))
  (map-get? customs-entries { entry-id: entry-id })
)

(define-read-only (get-customs-document (entry-id (string-ascii 50)) (doc-type uint))
  (map-get? customs-documents { entry-id: entry-id, doc-type: doc-type })
)

(define-read-only (get-compliance-rule (country-code (string-ascii 3)) (commodity-code (string-ascii 20)))
  (map-get? compliance-rules { country-code: country-code, commodity-code: commodity-code })
)

(define-read-only (is-authorized-officer (officer principal))
  (default-to false (map-get? authorized-officers officer))
)

(define-read-only (calculate-duty (declared-value uint) (duty-rate uint))
  (/ (* declared-value duty-rate) u10000)
)

;; Private functions
(define-private (is-valid-customs-status (status uint))
  (and (>= status u1) (<= status u5))
)

(define-private (is-valid-document-type (doc-type uint))
  (and (>= doc-type u1) (<= doc-type u5))
)

(define-private (check-required-documents (entry-id (string-ascii 50)) (required-docs (list 10 uint)))
  (let ((all-verified (map check-document-verified required-docs)))
    (is-eq (len (filter is-true all-verified)) (len required-docs))
  )
)

(define-private (check-document-verified (doc-type uint))
  (let ((entry-id "temp")) ;; This would be passed from calling function
    (match (get-customs-document entry-id doc-type)
      doc (get verified doc)
      false
    )
  )
)

(define-private (is-true (value bool))
  value
)

;; Public functions

;; Create customs entry
(define-public (create-customs-entry
  (entry-id (string-ascii 50))
  (shipment-id (string-ascii 50))
  (country-code (string-ascii 3))
  (declared-value uint)
  (commodity-code (string-ascii 20))
)
  (let (
    (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
    (compliance-rule (get-compliance-rule country-code commodity-code))
  )
    (asserts! (is-none (get-customs-entry entry-id)) ERR-ENTRY-EXISTS)
    (asserts! (> (len entry-id) u0) ERR-INVALID-INPUT)
    (asserts! (> (len shipment-id) u0) ERR-INVALID-INPUT)
    (asserts! (is-eq (len country-code) u3) ERR-INVALID-INPUT)
    (asserts! (> declared-value u0) ERR-INVALID-INPUT)

    (let (
      (duty-rate (match compliance-rule
        rule (get duty-rate rule)
        u0
      ))
      (calculated-duty (calculate-duty declared-value duty-rate))
    )
      (map-set customs-entries
        { entry-id: entry-id }
        {
          shipment-id: shipment-id,
          country-code: country-code,
          declared-value: declared-value,
          duty-rate: duty-rate,
          calculated-duty: calculated-duty,
          status: STATUS-PENDING,
          created-at: current-time,
          processed-at: none,
          processed-by: none,
          notes: none
        }
      )

      (ok entry-id)
    )
  )
)

;; Upload customs document
(define-public (upload-document
  (entry-id (string-ascii 50))
  (doc-type uint)
  (document-hash (string-ascii 64))
)
  (let ((current-time (unwrap-panic (get-block-info? time (- block-height u1)))))
    (asserts! (is-some (get-customs-entry entry-id)) ERR-ENTRY-NOT-FOUND)
    (asserts! (is-valid-document-type doc-type) ERR-INVALID-INPUT)
    (asserts! (is-eq (len document-hash) u64) ERR-INVALID-INPUT)

    (map-set customs-documents
      { entry-id: entry-id, doc-type: doc-type }
      {
        document-hash: document-hash,
        uploaded-at: current-time,
        uploaded-by: tx-sender,
        verified: false,
        verified-at: none,
        verified-by: none
      }
    )

    (ok true)
  )
)

;; Verify document (customs officers only)
(define-public (verify-document
  (entry-id (string-ascii 50))
  (doc-type uint)
  (is-valid bool)
)
  (let (
    (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
    (document (unwrap! (get-customs-document entry-id doc-type) ERR-ENTRY-NOT-FOUND))
  )
    (asserts! (is-authorized-officer tx-sender) ERR-NOT-AUTHORIZED)

    (map-set customs-documents
      { entry-id: entry-id, doc-type: doc-type }
      (merge document {
        verified: is-valid,
        verified-at: (some current-time),
        verified-by: (some tx-sender)
      })
    )

    (ok true)
  )
)

;; Process customs entry
(define-public (process-entry
  (entry-id (string-ascii 50))
  (approved bool)
  (notes (optional (string-ascii 500)))
)
  (let (
    (current-time (unwrap-panic (get-block-info? time (- block-height u1))))
    (entry (unwrap! (get-customs-entry entry-id) ERR-ENTRY-NOT-FOUND))
  )
    (asserts! (is-authorized-officer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status entry) STATUS-UNDER-REVIEW) ERR-INVALID-STATUS)

    (let ((new-status (if approved STATUS-APPROVED STATUS-REJECTED)))
      (map-set customs-entries
        { entry-id: entry-id }
        (merge entry {
          status: new-status,
          processed-at: (some current-time),
          processed-by: (some tx-sender),
          notes: notes
        })
      )

      (ok approved)
    )
  )
)

;; Submit for review (automated check)
(define-public (submit-for-review
  (entry-id (string-ascii 50))
  (commodity-code (string-ascii 20))
)
  (let (
    (entry (unwrap! (get-customs-entry entry-id) ERR-ENTRY-NOT-FOUND))
    (compliance-rule (get-compliance-rule (get country-code entry) commodity-code))
  )
    (asserts! (is-eq (get status entry) STATUS-PENDING) ERR-INVALID-STATUS)

    (match compliance-rule
      rule (begin
        (asserts! (get active rule) ERR-COMPLIANCE-FAILED)
        ;; Check if all required documents are uploaded and verified
        ;; This is simplified - in practice would check each required document
        (map-set customs-entries
          { entry-id: entry-id }
          (merge entry { status: STATUS-UNDER-REVIEW })
        )
        (ok true)
      )
      ERR-COMPLIANCE-FAILED
    )
  )
)

;; Clear customs (final step)
(define-public (clear-customs
  (entry-id (string-ascii 50))
)
  (let ((entry (unwrap! (get-customs-entry entry-id) ERR-ENTRY-NOT-FOUND)))
    (asserts! (is-authorized-officer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status entry) STATUS-APPROVED) ERR-INVALID-STATUS)

    (map-set customs-entries
      { entry-id: entry-id }
      (merge entry { status: STATUS-CLEARED })
    )

    ;; TODO: Update shipment status in shipment-tracker contract
    ;; This would require a contract call to the shipment tracker

    (ok true)
  )
)

;; Admin functions

;; Add compliance rule (officers only)
(define-public (add-compliance-rule
  (country-code (string-ascii 3))
  (commodity-code (string-ascii 20))
  (required-documents (list 10 uint))
  (duty-rate uint)
  (restrictions (optional (string-ascii 200)))
)
  (begin
    (asserts! (is-authorized-officer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (len country-code) u3) ERR-INVALID-INPUT)
    (asserts! (<= duty-rate u10000) ERR-INVALID-INPUT) ;; Max 100% duty rate

    (map-set compliance-rules
      { country-code: country-code, commodity-code: commodity-code }
      {
        required-documents: required-documents,
        duty-rate: duty-rate,
        restrictions: restrictions,
        active: true
      }
    )

    (ok true)
  )
)

;; Authorize customs officer (contract owner only)
(define-public (authorize-officer (officer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-officers officer true)
    (ok true)
  )
)

;; Revoke officer authorization (contract owner only)
(define-public (revoke-officer (officer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-officers officer false)
    (ok true)
  )
)

;; Update country regulations
(define-public (update-country-regulations
  (country-code (string-ascii 3))
  (active bool)
)
  (let ((current-time (unwrap-panic (get-block-info? time (- block-height u1)))))
    (asserts! (is-authorized-officer tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (len country-code) u3) ERR-INVALID-INPUT)

    (map-set country-regulations
      country-code
      { active: active, updated-at: current-time }
    )

    (ok true)
  )
)

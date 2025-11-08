;; Adverse Event Coordinator
;; Drug safety surveillance platform for collecting medication side effects, analyzing patterns, and coordinating regulatory submissions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-severity (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-invalid-signal (err u106))

;; Data Variables
(define-data-var event-id-nonce uint u0)
(define-data-var signal-id-nonce uint u0)
(define-data-var submission-id-nonce uint u0)
(define-data-var followup-id-nonce uint u0)

;; Severity levels: 1=mild, 2=moderate, 3=severe, 4=life-threatening, 5=fatal
;; Status types: 1=reported, 2=under-review, 3=verified, 4=closed
;; Signal levels: 1=none, 2=potential, 3=confirmed, 4=critical

;; Data Maps

;; Adverse event reports
(define-map adverse-events
    { event-id: uint }
    {
        reporter: principal,
        drug-name: (string-ascii 100),
        patient-age: uint,
        patient-gender: (string-ascii 10),
        severity: uint,
        description: (string-utf8 500),
        reported-at: uint,
        status: uint,
        signal-level: uint,
        outcome: (string-ascii 50)
    }
)

;; Safety signals tracking
(define-map safety-signals
    { signal-id: uint }
    {
        drug-name: (string-ascii 100),
        event-type: (string-ascii 100),
        severity-level: uint,
        occurrence-count: uint,
        first-detected: uint,
        last-updated: uint,
        status: uint,
        risk-assessment: (string-utf8 300)
    }
)

;; Regulatory submissions
(define-map regulatory-submissions
    { submission-id: uint }
    {
        event-id: uint,
        authority: (string-ascii 100),
        submission-type: (string-ascii 50),
        submitted-by: principal,
        submitted-at: uint,
        status: uint,
        reference-number: (string-ascii 50)
    }
)

;; Follow-up cases
(define-map followup-cases
    { followup-id: uint }
    {
        event-id: uint,
        followup-date: uint,
        updated-by: principal,
        update-description: (string-utf8 500),
        new-status: uint,
        resolution-notes: (string-utf8 300)
    }
)

;; Reporter authorization
(define-map authorized-reporters
    { reporter: principal }
    { authorized: bool, role: (string-ascii 50) }
)

;; Drug tracking
(define-map drug-statistics
    { drug-name: (string-ascii 100) }
    {
        total-events: uint,
        severe-events: uint,
        last-event: uint,
        risk-score: uint
    }
)

;; Event index by reporter
(define-map reporter-events
    { reporter: principal, index: uint }
    { event-id: uint }
)

(define-map reporter-event-count
    { reporter: principal }
    { count: uint }
)

;; Read-only functions

(define-read-only (get-adverse-event (event-id uint))
    (map-get? adverse-events { event-id: event-id })
)

(define-read-only (get-safety-signal (signal-id uint))
    (map-get? safety-signals { signal-id: signal-id })
)

(define-read-only (get-regulatory-submission (submission-id uint))
    (map-get? regulatory-submissions { submission-id: submission-id })
)

(define-read-only (get-followup-case (followup-id uint))
    (map-get? followup-cases { followup-id: followup-id })
)

(define-read-only (get-drug-statistics (drug-name (string-ascii 100)))
    (map-get? drug-statistics { drug-name: drug-name })
)

(define-read-only (is-authorized-reporter (reporter principal))
    (default-to false (get authorized (map-get? authorized-reporters { reporter: reporter })))
)

(define-read-only (get-reporter-role (reporter principal))
    (get role (map-get? authorized-reporters { reporter: reporter }))
)

(define-read-only (get-current-event-id)
    (var-get event-id-nonce)
)

(define-read-only (get-current-signal-id)
    (var-get signal-id-nonce)
)

(define-read-only (get-reporter-event-count-value (reporter principal))
    (default-to u0 (get count (map-get? reporter-event-count { reporter: reporter })))
)

;; Authorization functions

(define-public (authorize-reporter (reporter principal) (role (string-ascii 50)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set authorized-reporters
            { reporter: reporter }
            { authorized: true, role: role }
        ))
    )
)

(define-public (revoke-reporter (reporter principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set authorized-reporters
            { reporter: reporter }
            { authorized: false, role: "revoked" }
        ))
    )
)

;; Core functions

(define-public (report-adverse-event
    (drug-name (string-ascii 100))
    (patient-age uint)
    (patient-gender (string-ascii 10))
    (severity uint)
    (description (string-utf8 500))
    (outcome (string-ascii 50))
)
    (let
        (
            (event-id (+ (var-get event-id-nonce) u1))
            (reporter-count (get-reporter-event-count-value tx-sender))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        (asserts! (and (>= severity u1) (<= severity u5)) err-invalid-severity)
        
        (map-set adverse-events
            { event-id: event-id }
            {
                reporter: tx-sender,
                drug-name: drug-name,
                patient-age: patient-age,
                patient-gender: patient-gender,
                severity: severity,
                description: description,
                reported-at: stacks-block-height,
                status: u1,
                signal-level: u1,
                outcome: outcome
            }
        )
        
        ;; Update reporter event index
        (map-set reporter-events
            { reporter: tx-sender, index: reporter-count }
            { event-id: event-id }
        )
        
        (map-set reporter-event-count
            { reporter: tx-sender }
            { count: (+ reporter-count u1) }
        )
        
        ;; Update drug statistics
        (match (map-get? drug-statistics { drug-name: drug-name })
            drug-stats
                (map-set drug-statistics
                    { drug-name: drug-name }
                    {
                        total-events: (+ (get total-events drug-stats) u1),
                        severe-events: (if (>= severity u3) (+ (get severe-events drug-stats) u1) (get severe-events drug-stats)),
                        last-event: stacks-block-height,
                        risk-score: (get risk-score drug-stats)
                    }
                )
            (map-set drug-statistics
                { drug-name: drug-name }
                {
                    total-events: u1,
                    severe-events: (if (>= severity u3) u1 u0),
                    last-event: stacks-block-height,
                    risk-score: u0
                }
            )
        )
        
        (var-set event-id-nonce event-id)
        (ok event-id)
    )
)

(define-public (update-event-status (event-id uint) (new-status uint))
    (let
        (
            (event (unwrap! (map-get? adverse-events { event-id: event-id }) err-not-found))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        (asserts! (and (>= new-status u1) (<= new-status u4)) err-invalid-status)
        
        (ok (map-set adverse-events
            { event-id: event-id }
            (merge event { status: new-status })
        ))
    )
)

(define-public (create-safety-signal
    (drug-name (string-ascii 100))
    (event-type (string-ascii 100))
    (severity-level uint)
    (risk-assessment (string-utf8 300))
)
    (let
        (
            (signal-id (+ (var-get signal-id-nonce) u1))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        (asserts! (and (>= severity-level u1) (<= severity-level u4)) err-invalid-signal)
        
        (map-set safety-signals
            { signal-id: signal-id }
            {
                drug-name: drug-name,
                event-type: event-type,
                severity-level: severity-level,
                occurrence-count: u1,
                first-detected: stacks-block-height,
                last-updated: stacks-block-height,
                status: u1,
                risk-assessment: risk-assessment
            }
        )
        
        (var-set signal-id-nonce signal-id)
        (ok signal-id)
    )
)

(define-public (update-safety-signal (signal-id uint) (new-occurrence-count uint) (new-risk-assessment (string-utf8 300)))
    (let
        (
            (signal (unwrap! (map-get? safety-signals { signal-id: signal-id }) err-not-found))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        
        (ok (map-set safety-signals
            { signal-id: signal-id }
            (merge signal {
                occurrence-count: new-occurrence-count,
                last-updated: stacks-block-height,
                risk-assessment: new-risk-assessment
            })
        ))
    )
)

(define-public (submit-to-authority
    (event-id uint)
    (authority (string-ascii 100))
    (submission-type (string-ascii 50))
    (reference-number (string-ascii 50))
)
    (let
        (
            (submission-id (+ (var-get submission-id-nonce) u1))
            (event (unwrap! (map-get? adverse-events { event-id: event-id }) err-not-found))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        
        (map-set regulatory-submissions
            { submission-id: submission-id }
            {
                event-id: event-id,
                authority: authority,
                submission-type: submission-type,
                submitted-by: tx-sender,
                submitted-at: stacks-block-height,
                status: u1,
                reference-number: reference-number
            }
        )
        
        (var-set submission-id-nonce submission-id)
        (ok submission-id)
    )
)

(define-public (update-submission-status (submission-id uint) (new-status uint))
    (let
        (
            (submission (unwrap! (map-get? regulatory-submissions { submission-id: submission-id }) err-not-found))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        
        (ok (map-set regulatory-submissions
            { submission-id: submission-id }
            (merge submission { status: new-status })
        ))
    )
)

(define-public (add-followup
    (event-id uint)
    (update-description (string-utf8 500))
    (new-status uint)
    (resolution-notes (string-utf8 300))
)
    (let
        (
            (followup-id (+ (var-get followup-id-nonce) u1))
            (event (unwrap! (map-get? adverse-events { event-id: event-id }) err-not-found))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        
        (map-set followup-cases
            { followup-id: followup-id }
            {
                event-id: event-id,
                followup-date: stacks-block-height,
                updated-by: tx-sender,
                update-description: update-description,
                new-status: new-status,
                resolution-notes: resolution-notes
            }
        )
        
        ;; Update the original event status
        (map-set adverse-events
            { event-id: event-id }
            (merge event { status: new-status })
        )
        
        (var-set followup-id-nonce followup-id)
        (ok followup-id)
    )
)

(define-public (update-event-signal-level (event-id uint) (new-signal-level uint))
    (let
        (
            (event (unwrap! (map-get? adverse-events { event-id: event-id }) err-not-found))
        )
        (asserts! (is-authorized-reporter tx-sender) err-unauthorized)
        (asserts! (and (>= new-signal-level u1) (<= new-signal-level u4)) err-invalid-signal)
        
        (ok (map-set adverse-events
            { event-id: event-id }
            (merge event { signal-level: new-signal-level })
        ))
    )
)

(define-public (update-drug-risk-score (drug-name (string-ascii 100)) (new-risk-score uint))
    (let
        (
            (drug-stats (unwrap! (map-get? drug-statistics { drug-name: drug-name }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (ok (map-set drug-statistics
            { drug-name: drug-name }
            (merge drug-stats { risk-score: new-risk-score })
        ))
    )
)


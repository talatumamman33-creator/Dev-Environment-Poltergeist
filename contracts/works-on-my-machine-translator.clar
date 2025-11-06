;; works-on-my-machine-translator
;; Converts "cannot reproduce" into actionable diffs
;; Tracks environment-specific bugs, solutions, and reputation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-already-voted (err u105))
(define-constant err-insufficient-reputation (err u106))

;; Data Variables
(define-data-var bug-counter uint u0)
(define-data-var solution-counter uint u0)
(define-data-var environment-counter uint u0)

;; Data Maps
(define-map bugs
    { bug-id: uint }
    {
        reporter: principal,
        title: (string-ascii 256),
        description: (string-ascii 1024),
        environment-id: uint,
        status: (string-ascii 20),
        bounty: uint,
        created-at: uint,
        solution-count: uint
    }
)

(define-map solutions
    { solution-id: uint }
    {
        bug-id: uint,
        proposer: principal,
        description: (string-ascii 1024),
        verification-notes: (string-ascii 512),
        upvotes: uint,
        downvotes: uint,
        status: (string-ascii 20),
        created-at: uint
    }
)

(define-map environments
    { environment-id: uint }
    {
        creator: principal,
        os: (string-ascii 50),
        os-version: (string-ascii 50),
        runtime: (string-ascii 50),
        runtime-version: (string-ascii 50),
        additional-info: (string-ascii 512)
    }
)

(define-map user-reputation
    { user: principal }
    { score: uint }
)

(define-map solution-votes
    { solution-id: uint, voter: principal }
    { vote-type: bool }
)

;; Private Functions
(define-private (increment-bug-counter)
    (let ((current (var-get bug-counter)))
        (var-set bug-counter (+ current u1))
        current
    )
)

(define-private (increment-solution-counter)
    (let ((current (var-get solution-counter)))
        (var-set solution-counter (+ current u1))
        current
    )
)

(define-private (increment-environment-counter)
    (let ((current (var-get environment-counter)))
        (var-set environment-counter (+ current u1))
        current
    )
)

(define-private (get-reputation (user principal))
    (default-to u0 (get score (map-get? user-reputation { user: user })))
)

(define-private (add-reputation (user principal) (amount uint))
    (begin
        (map-set user-reputation { user: user } { score: (+ (get-reputation user) amount) })
        true
    )
)

(define-private (subtract-reputation (user principal) (amount uint))
    (let ((current-rep (get-reputation user)))
        (if (>= current-rep amount)
            (map-set user-reputation { user: user } { score: (- current-rep amount) })
            (map-set user-reputation { user: user } { score: u0 })
        )
        true
    )
)

;; Public Functions

;; Register a new environment configuration
(define-public (register-environment (os (string-ascii 50)) (os-version (string-ascii 50)) 
                                     (runtime (string-ascii 50)) (runtime-version (string-ascii 50))
                                     (additional-info (string-ascii 512)))
    (let ((env-id (increment-environment-counter)))
        (map-set environments
            { environment-id: env-id }
            {
                creator: tx-sender,
                os: os,
                os-version: os-version,
                runtime: runtime,
                runtime-version: runtime-version,
                additional-info: additional-info
            }
        )
        (ok env-id)
    )
)

;; Report a new bug with bounty
(define-public (report-bug (title (string-ascii 256)) (description (string-ascii 1024)) 
                          (environment-id uint) (bounty uint))
    (let ((bug-id (increment-bug-counter)))
        (asserts! (> (len title) u0) err-invalid-input)
        (asserts! (> (len description) u0) err-invalid-input)
        (asserts! (is-some (map-get? environments { environment-id: environment-id })) err-not-found)
        
        (map-set bugs
            { bug-id: bug-id }
            {
                reporter: tx-sender,
                title: title,
                description: description,
                environment-id: environment-id,
                status: "open",
                bounty: bounty,
                created-at: stacks-block-height,
                solution-count: u0
            }
        )
        (add-reputation tx-sender u10)
        (ok bug-id)
    )
)

;; Propose a solution to a bug
(define-public (propose-solution (bug-id uint) (description (string-ascii 1024)) 
                                (verification-notes (string-ascii 512)))
    (let (
        (solution-id (increment-solution-counter))
        (bug-info (unwrap! (map-get? bugs { bug-id: bug-id }) err-not-found))
    )
        (asserts! (> (len description) u0) err-invalid-input)
        (asserts! (is-eq (get status bug-info) "open") err-invalid-input)
        
        (map-set solutions
            { solution-id: solution-id }
            {
                bug-id: bug-id,
                proposer: tx-sender,
                description: description,
                verification-notes: verification-notes,
                upvotes: u0,
                downvotes: u0,
                status: "pending",
                created-at: stacks-block-height
            }
        )
        
        (map-set bugs
            { bug-id: bug-id }
            (merge bug-info { solution-count: (+ (get solution-count bug-info) u1) })
        )
        
        (add-reputation tx-sender u5)
        (ok solution-id)
    )
)

;; Vote on a solution
(define-public (vote-solution (solution-id uint) (upvote bool))
    (let (
        (solution-info (unwrap! (map-get? solutions { solution-id: solution-id }) err-not-found))
        (existing-vote (map-get? solution-votes { solution-id: solution-id, voter: tx-sender }))
    )
        (asserts! (is-none existing-vote) err-already-voted)
        (asserts! (>= (get-reputation tx-sender) u10) err-insufficient-reputation)
        
        (map-set solution-votes
            { solution-id: solution-id, voter: tx-sender }
            { vote-type: upvote }
        )
        
        (if upvote
            (begin
                (map-set solutions
                    { solution-id: solution-id }
                    (merge solution-info { upvotes: (+ (get upvotes solution-info) u1) })
                )
                (add-reputation (get proposer solution-info) u2)
            )
            (begin
                (map-set solutions
                    { solution-id: solution-id }
                    (merge solution-info { downvotes: (+ (get downvotes solution-info) u1) })
                )
                (subtract-reputation (get proposer solution-info) u1)
            )
        )
        (ok true)
    )
)

;; Mark solution as verified (only bug reporter can do this)
(define-public (verify-solution (solution-id uint))
    (let (
        (solution-info (unwrap! (map-get? solutions { solution-id: solution-id }) err-not-found))
        (bug-info (unwrap! (map-get? bugs { bug-id: (get bug-id solution-info) }) err-not-found))
    )
        (asserts! (is-eq tx-sender (get reporter bug-info)) err-unauthorized)
        (asserts! (is-eq (get status solution-info) "pending") err-invalid-input)
        
        (map-set solutions
            { solution-id: solution-id }
            (merge solution-info { status: "verified" })
        )
        
        (map-set bugs
            { bug-id: (get bug-id solution-info) }
            (merge bug-info { status: "resolved" })
        )
        
        (add-reputation (get proposer solution-info) u50)
        (ok true)
    )
)

;; Close a bug (only reporter or contract owner)
(define-public (close-bug (bug-id uint))
    (let ((bug-info (unwrap! (map-get? bugs { bug-id: bug-id }) err-not-found)))
        (asserts! (or (is-eq tx-sender (get reporter bug-info)) (is-eq tx-sender contract-owner)) 
                  err-unauthorized)
        
        (map-set bugs
            { bug-id: bug-id }
            (merge bug-info { status: "closed" })
        )
        (ok true)
    )
)

;; Read-only functions

(define-read-only (get-bug (bug-id uint))
    (map-get? bugs { bug-id: bug-id })
)

(define-read-only (get-solution (solution-id uint))
    (map-get? solutions { solution-id: solution-id })
)

(define-read-only (get-environment (environment-id uint))
    (map-get? environments { environment-id: environment-id })
)

(define-read-only (get-user-reputation (user principal))
    (ok (get-reputation user))
)

(define-read-only (get-bug-count)
    (ok (var-get bug-counter))
)

(define-read-only (get-solution-count)
    (ok (var-get solution-counter))
)

(define-read-only (has-voted (solution-id uint) (voter principal))
    (is-some (map-get? solution-votes { solution-id: solution-id, voter: voter }))
)


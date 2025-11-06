;; dependency-jenga-simulator
;; Models which package update collapses everything
;; Tracks dependency trees, compatibility, and breaking changes

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-invalid-input (err u204))
(define-constant err-incompatible (err u205))
(define-constant err-circular-dependency (err u206))

;; Data Variables
(define-data-var package-counter uint u0)
(define-data-var version-counter uint u0)
(define-data-var conflict-counter uint u0)
(define-data-var simulation-counter uint u0)

;; Data Maps
(define-map packages
    { package-id: uint }
    {
        creator: principal,
        name: (string-ascii 128),
        description: (string-ascii 512),
        created-at: uint,
        version-count: uint
    }
)

(define-map package-versions
    { version-id: uint }
    {
        package-id: uint,
        version: (string-ascii 50),
        release-date: uint,
        is-stable: bool,
        breaking-changes: (string-ascii 512),
        dependency-count: uint
    }
)

(define-map dependencies
    { version-id: uint, dependency-index: uint }
    {
        required-package-id: uint,
        required-version: (string-ascii 50),
        is-optional: bool
    }
)

(define-map conflicts
    { conflict-id: uint }
    {
        reporter: principal,
        version-id-a: uint,
        version-id-b: uint,
        description: (string-ascii 512),
        severity: uint,
        reported-at: uint,
        is-resolved: bool
    }
)

(define-map simulations
    { simulation-id: uint }
    {
        initiator: principal,
        from-version-id: uint,
        to-version-id: uint,
        result: (string-ascii 50),
        risk-score: uint,
        notes: (string-ascii 512),
        simulated-at: uint
    }
)

(define-map compatibility-matrix
    { version-id-a: uint, version-id-b: uint }
    { is-compatible: bool, verified-by: principal, verified-at: uint }
)

(define-map package-name-lookup
    { package-name: (string-ascii 128) }
    { package-id: uint }
)

;; Private Functions
(define-private (increment-package-counter)
    (let ((current (var-get package-counter)))
        (var-set package-counter (+ current u1))
        current
    )
)

(define-private (increment-version-counter)
    (let ((current (var-get version-counter)))
        (var-set version-counter (+ current u1))
        current
    )
)

(define-private (increment-conflict-counter)
    (let ((current (var-get conflict-counter)))
        (var-set conflict-counter (+ current u1))
        current
    )
)

(define-private (increment-simulation-counter)
    (let ((current (var-get simulation-counter)))
        (var-set simulation-counter (+ current u1))
        current
    )
)

(define-private (calculate-risk-score (breaking bool) (dependency-count uint))
    (if breaking
        (+ u50 (* dependency-count u10))
        (* dependency-count u5)
    )
)

;; Public Functions

;; Register a new package
(define-public (register-package (name (string-ascii 128)) (description (string-ascii 512)))
    (let ((package-id (increment-package-counter)))
        (asserts! (> (len name) u0) err-invalid-input)
        (asserts! (is-none (map-get? package-name-lookup { package-name: name })) err-already-exists)
        
        (map-set packages
            { package-id: package-id }
            {
                creator: tx-sender,
                name: name,
                description: description,
                created-at: stacks-block-height,
                version-count: u0
            }
        )
        
        (map-set package-name-lookup { package-name: name } { package-id: package-id })
        (ok package-id)
    )
)

;; Register a new package version
(define-public (register-version (package-id uint) (version (string-ascii 50)) 
                                (is-stable bool) (breaking-changes (string-ascii 512)))
    (let (
        (version-id (increment-version-counter))
        (package-info (unwrap! (map-get? packages { package-id: package-id }) err-not-found))
    )
        (asserts! (> (len version) u0) err-invalid-input)
        (asserts! (is-eq tx-sender (get creator package-info)) err-unauthorized)
        
        (map-set package-versions
            { version-id: version-id }
            {
                package-id: package-id,
                version: version,
                release-date: stacks-block-height,
                is-stable: is-stable,
                breaking-changes: breaking-changes,
                dependency-count: u0
            }
        )
        
        (map-set packages
            { package-id: package-id }
            (merge package-info { version-count: (+ (get version-count package-info) u1) })
        )
        
        (ok version-id)
    )
)

;; Add a dependency to a version
(define-public (add-dependency (version-id uint) (required-package-id uint) 
                              (required-version (string-ascii 50)) (is-optional bool))
    (let (
        (version-info (unwrap! (map-get? package-versions { version-id: version-id }) err-not-found))
        (required-package (unwrap! (map-get? packages { package-id: required-package-id }) err-not-found))
        (dep-index (get dependency-count version-info))
    )
        (asserts! (> (len required-version) u0) err-invalid-input)
        
        (map-set dependencies
            { version-id: version-id, dependency-index: dep-index }
            {
                required-package-id: required-package-id,
                required-version: required-version,
                is-optional: is-optional
            }
        )
        
        (map-set package-versions
            { version-id: version-id }
            (merge version-info { dependency-count: (+ dep-index u1) })
        )
        
        (ok dep-index)
    )
)

;; Report a conflict between two versions
(define-public (report-conflict (version-id-a uint) (version-id-b uint) 
                               (description (string-ascii 512)) (severity uint))
    (let ((conflict-id (increment-conflict-counter)))
        (asserts! (is-some (map-get? package-versions { version-id: version-id-a })) err-not-found)
        (asserts! (is-some (map-get? package-versions { version-id: version-id-b })) err-not-found)
        (asserts! (> (len description) u0) err-invalid-input)
        (asserts! (<= severity u10) err-invalid-input)
        
        (map-set conflicts
            { conflict-id: conflict-id }
            {
                reporter: tx-sender,
                version-id-a: version-id-a,
                version-id-b: version-id-b,
                description: description,
                severity: severity,
                reported-at: stacks-block-height,
                is-resolved: false
            }
        )
        
        (ok conflict-id)
    )
)

;; Simulate an update from one version to another
(define-public (simulate-update (from-version-id uint) (to-version-id uint) (notes (string-ascii 512)))
    (let (
        (simulation-id (increment-simulation-counter))
        (from-version (unwrap! (map-get? package-versions { version-id: from-version-id }) err-not-found))
        (to-version (unwrap! (map-get? package-versions { version-id: to-version-id }) err-not-found))
        (has-breaking (> (len (get breaking-changes to-version)) u0))
        (risk (calculate-risk-score has-breaking (get dependency-count to-version)))
    )
        (asserts! (is-eq (get package-id from-version) (get package-id to-version)) err-invalid-input)
        
        (map-set simulations
            { simulation-id: simulation-id }
            {
                initiator: tx-sender,
                from-version-id: from-version-id,
                to-version-id: to-version-id,
                result: (if (< risk u50) "safe" (if (< risk u80) "moderate" "risky")),
                risk-score: risk,
                notes: notes,
                simulated-at: stacks-block-height
            }
        )
        
        (ok simulation-id)
    )
)

;; Mark compatibility between two versions
(define-public (mark-compatibility (version-id-a uint) (version-id-b uint) (is-compatible bool))
    (begin
        (asserts! (is-some (map-get? package-versions { version-id: version-id-a })) err-not-found)
        (asserts! (is-some (map-get? package-versions { version-id: version-id-b })) err-not-found)
        
        (map-set compatibility-matrix
            { version-id-a: version-id-a, version-id-b: version-id-b }
            { is-compatible: is-compatible, verified-by: tx-sender, verified-at: stacks-block-height }
        )
        
        (ok true)
    )
)

;; Resolve a conflict
(define-public (resolve-conflict (conflict-id uint))
    (let ((conflict-info (unwrap! (map-get? conflicts { conflict-id: conflict-id }) err-not-found)))
        (asserts! (or (is-eq tx-sender (get reporter conflict-info)) (is-eq tx-sender contract-owner))
                  err-unauthorized)
        
        (map-set conflicts
            { conflict-id: conflict-id }
            (merge conflict-info { is-resolved: true })
        )
        
        (ok true)
    )
)

;; Read-only functions

(define-read-only (get-package (package-id uint))
    (map-get? packages { package-id: package-id })
)

(define-read-only (get-package-by-name (name (string-ascii 128)))
    (match (map-get? package-name-lookup { package-name: name })
        lookup-result (map-get? packages { package-id: (get package-id lookup-result) })
        none
    )
)

(define-read-only (get-version (version-id uint))
    (map-get? package-versions { version-id: version-id })
)

(define-read-only (get-dependency (version-id uint) (dependency-index uint))
    (map-get? dependencies { version-id: version-id, dependency-index: dependency-index })
)

(define-read-only (get-conflict (conflict-id uint))
    (map-get? conflicts { conflict-id: conflict-id })
)

(define-read-only (get-simulation (simulation-id uint))
    (map-get? simulations { simulation-id: simulation-id })
)

(define-read-only (check-compatibility (version-id-a uint) (version-id-b uint))
    (map-get? compatibility-matrix { version-id-a: version-id-a, version-id-b: version-id-b })
)

(define-read-only (get-package-count)
    (ok (var-get package-counter))
)

(define-read-only (get-version-count)
    (ok (var-get version-counter))
)

(define-read-only (get-conflict-count)
    (ok (var-get conflict-counter))
)

(define-read-only (get-simulation-count)
    (ok (var-get simulation-counter))
)


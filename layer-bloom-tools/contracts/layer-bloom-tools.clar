;; LayerBloom - Cross-Chain Communication Platform
;; Decentralized bloom filter network for blockchain interoperability

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-GATEWAY-NOT-FOUND (err u101))
(define-constant ERR-INVALID-MESSAGE (err u102))
(define-constant ERR-INSUFFICIENT-STAKE (err u103))
(define-constant ERR-MESSAGE-EXISTS (err u104))
(define-constant ERR-INVALID-HASH (err u105))
(define-constant ERR-REPUTATION-LOW (err u106))
(define-constant ERR-ROUTING-FAILED (err u107))

;; Configuration
(define-data-var contract-owner principal tx-sender)
(define-data-var minimum-stake uint u1000000)
(define-data-var reputation-threshold uint u75)
(define-data-var next-request-id uint u1)

;; Gateway registry
(define-map gateways 
    principal 
    {
        chain-name: (string-ascii 32),
        stake-amount: uint,
        reputation: uint,
        bloom-root: (buff 32),
        is-active: bool
    })

;; Message tracking
(define-map messages 
    (buff 32)
    {
        gateway: principal,
        proof: (buff 64),
        timestamp: uint,
        routing-count: uint
    })

;; Routing requests
(define-map routing-requests
    uint
    {
        orchestrator: principal,
        message-hashes: (list 10 (buff 32)),
        status: (string-ascii 16),
        timestamp: uint
    })

;; Cross-chain patterns
(define-map cross-chain-patterns
    {gateway-a: principal, gateway-b: principal}
    {
        routing-count: uint,
        success-rate: uint
    })

;; Admin functions
(define-public (set-owner (new-owner principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
        (ok (var-set contract-owner new-owner))))

(define-public (update-params (min-stake uint) (rep-threshold uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
        (var-set minimum-stake min-stake)
        (var-set reputation-threshold rep-threshold)
        (ok true)))

;; Gateway management
(define-public (deploy-gateway 
    (chain-name (string-ascii 32))
    (bloom-root (buff 32)))
    (let ((stake (var-get minimum-stake)))
        (begin
            (asserts! (>= (stx-get-balance tx-sender) stake) ERR-INSUFFICIENT-STAKE)
            (asserts! (is-none (map-get? gateways tx-sender)) ERR-GATEWAY-NOT-FOUND)
            (try! (stx-transfer? stake tx-sender (as-contract tx-sender)))
            (map-set gateways tx-sender {
                chain-name: chain-name,
                stake-amount: stake,
                reputation: u100,
                bloom-root: bloom-root,
                is-active: true
            })
            (ok tx-sender))))

(define-public (update-bloom-root (new-root (buff 32)))
    (match (map-get? gateways tx-sender)
        gateway-data 
        (begin
            (asserts! (get is-active gateway-data) ERR-UNAUTHORIZED)
            (asserts! (>= (get reputation gateway-data) (var-get reputation-threshold)) ERR-REPUTATION-LOW)
            (ok (map-set gateways tx-sender 
                        (merge gateway-data {bloom-root: new-root}))))
        ERR-GATEWAY-NOT-FOUND))

;; Message functions
(define-public (mint-message 
    (message-hash (buff 32))
    (proof (buff 64)))
    (match (map-get? gateways tx-sender)
        gateway-data
        (begin
            (asserts! (get is-active gateway-data) ERR-UNAUTHORIZED)
            (asserts! (is-none (map-get? messages message-hash)) ERR-MESSAGE-EXISTS)
            (map-set messages message-hash {
                gateway: tx-sender,
                proof: proof,
                timestamp: block-height,
                routing-count: u0
            })
            (ok message-hash))
        ERR-GATEWAY-NOT-FOUND))

;; Routing functions
(define-public (batch-route 
    (hash-list (list 10 (buff 32))))
    (let ((request-id (var-get next-request-id)))
        (begin
            (var-set next-request-id (+ request-id u1))
            (map-set routing-requests request-id {
                orchestrator: tx-sender,
                message-hashes: hash-list,
                status: "processing",
                timestamp: block-height
            })
            (let ((result (fold process-message hash-list true)))
                (if result
                    (begin
                        (map-set routing-requests request-id 
                                (merge (unwrap-panic (map-get? routing-requests request-id))
                                      {status: "completed"}))
                        (ok request-id))
                    ERR-ROUTING-FAILED)))))

(define-private (process-message (hash (buff 32)) (prev bool))
    (if (not prev)
        false
        (match (map-get? messages hash)
            msg-data
            (begin
                (map-set messages hash 
                         (merge msg-data {routing-count: (+ (get routing-count msg-data) u1)}))
                true)
            false)))

;; Cross-chain routing
(define-public (cross-chain-route 
    (partner-gateway principal)
    (message-hash (buff 32)))
    (match (map-get? gateways tx-sender)
        gateway-data
        (begin
            (asserts! (get is-active gateway-data) ERR-UNAUTHORIZED)
            (match (map-get? gateways partner-gateway)
                partner-data
                (begin
                    (asserts! (get is-active partner-data) ERR-GATEWAY-NOT-FOUND)
                    (let ((pattern-key {gateway-a: tx-sender, gateway-b: partner-gateway}))
                        (let ((current (default-to 
                                {routing-count: u0, success-rate: u100}
                                (map-get? cross-chain-patterns pattern-key))))
                            (map-set cross-chain-patterns pattern-key
                                     (merge current 
                                           {routing-count: (+ (get routing-count current) u1)}))))
                    (ok true))
                ERR-GATEWAY-NOT-FOUND))
        ERR-GATEWAY-NOT-FOUND))

;; Read-only functions
(define-read-only (get-gateway (gateway principal))
    (map-get? gateways gateway))

(define-read-only (get-message (hash (buff 32)))
    (map-get? messages hash))

(define-read-only (get-request (id uint))
    (map-get? routing-requests id))

(define-read-only (get-pattern (a principal) (b principal))
    (map-get? cross-chain-patterns {gateway-a: a, gateway-b: b}))

(define-read-only (get-params)
    {
        min-stake: (var-get minimum-stake),
        rep-threshold: (var-get reputation-threshold),
        owner: (var-get contract-owner)
    })
#lang racket/base
(module+ test
  (require rackunit racket/file racket/path racket/system racket/tcp racket/port racket/list
           openssl json (prefix-in ed: ed25519)
           waybill waybill-cli/commands waybill/release-url
           waybill/manifest/envelope waybill/manifest/ed25519
           waybill/selection)
  (define cli (find-executable-path "openssl"))
  (when cli
    (define root (make-temporary-file "waybill-ca-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define (p name) (build-path root name))
        (define (generate name cn)
          (unless (system* cli "req" "-x509" "-newkey" "rsa:2048" "-nodes"
                           "-keyout" (p (string-append name ".key"))
                           "-out" (p (string-append name ".pem"))
                           "-subj" (string-append "/CN=" cn) "-days" "1")
            (error 'tls-test "certificate generation failed")))
        (generate "server" "localhost")
        (generate "other" "other")
        (define ctx (ssl-make-server-context 'auto))
        (ssl-load-certificate-chain! ctx (p "server.pem"))
        (ssl-load-private-key! ctx (p "server.key"))
        (define listener (ssl-listen 0 4 #t "127.0.0.1" ctx))
        (define-values (_host port _remote-host _remote-port) (ssl-addresses listener #t))
        (define release-stalled-body (make-semaphore 0))
        (define retry-requests 0)
        (define service-retry-requests 0)
        ;; A complete release fixture exercises the boundary between TLS
        ;; retrieval and application-owned authentication.
        (define release-seed (make-bytes 32 23))
        (define release-public (ed:secret->public release-seed))
        (define release-body #"abc")
        (define release-digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        (define release-signature (ed:sign release-body release-seed))
        (define release-payload
          (jsexpr->bytes
           (hasheq 'id "fixture.app" 'channel "stable" 'version "1.1.0"
                   'minimum "1.0.0" 'rollout 100
                   'artifacts
                   (list (hasheq 'platform "fixture" 'arch "x64" 'size 3
                                 'sha256 release-digest 'filename "artifact.bin")))))
        (define (release-envelope signer)
          (define out (open-output-bytes))
          (write-signed-envelope release-payload "fixture-key" signer out)
          (get-output-bytes out))
        (define release-manifest (release-envelope (lambda (p) (ed:sign p release-seed))))
        (define invalid-manifest (release-envelope (lambda (_) (ed:sign #"wrong" release-seed))))
        (define manifest-requests 0)
        (define release-artifact-requests 0)
        (define (respond-bytes out body)
          (fprintf out "HTTP/1.1 200 OK\r\nContent-Length: ~a\r\nConnection: close\r\n\r\n"
                   (bytes-length body))
          (write-bytes body out))
        (define worker
          (thread
           (lambda ()
             (let loop ()
               (with-handlers ([exn:fail? void])
                 (define-values (in out) (ssl-accept listener))
                 (dynamic-wind
                   void
                   (lambda ()
                     (define request (read-bytes-line in 'any))
                     (let read-headers ()
                       (define line (read-bytes-line in 'any))
                       (unless (or (eof-object? line) (equal? line #"")) (read-headers)))
                     (cond
                       [(and (bytes? request) (regexp-match? #rx#"^GET /release/manifest.json " request))
                        (set! manifest-requests (add1 manifest-requests))
                        (if (= manifest-requests 1)
                            (write-bytes #"HTTP/1.1 503 Service Unavailable\r\nRetry-After: 0\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)
                            (respond-bytes out release-manifest))]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /release/tampered.json " request))
                        (respond-bytes out invalid-manifest)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /release/artifact.sig " request))
                        (respond-bytes out release-signature)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /release/artifact.bin " request))
                        (set! release-artifact-requests (add1 release-artifact-requests))
                        (respond-bytes out release-body)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /redirect " request))
                        (write-bytes #"HTTP/1.1 302 Found\r\nLocation: /artifact\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /html-sidecar " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Type: Text/HTML; charset=utf-8\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /html-redirect " request))
                        (write-bytes #"HTTP/1.1 302 Found\r\nContent-Type: text/html\r\nLocation: /artifact\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /downgrade " request))
                        (write-bytes #"HTTP/1.1 302 Found\r\nLocation: http://localhost/artifact\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /retry-once " request))
                        (set! retry-requests (add1 retry-requests))
                        (if (= retry-requests 1)
                            (write-bytes #"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)
                            (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out))]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /service-retry " request))
                        (set! service-retry-requests (add1 service-retry-requests))
                        (if (= service-retry-requests 1)
                            (write-bytes #"HTTP/1.1 503 Service Unavailable\r\nRetry-After: 0\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)
                            (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out))]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /bad-retry " request))
                        (write-bytes #"HTTP/1.1 502 Bad Gateway\r\nRetry-After: invalid\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /no-retry-header " request))
                        (write-bytes #"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /rate-limit " request))
                        (write-bytes #"HTTP/1.1 429 Too Many Requests\r\nRetry-After: 60\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /missing " request))
                        (write-bytes #"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /truncated " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nab" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /duplicate-length " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /unexpected-encoding " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /ambiguous-framing " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 3\r\nConnection: close\r\n\r\n3\r\nabc\r\n0\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /unsupported-transfer " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip\r\nConnection: close\r\n\r\nabc" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /chunked " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n3\r\nabc\r\n0\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /close-delimited " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nabc" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /empty " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" out)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /stall-body " request))
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\na" out)
                        (flush-output out)
                        ;; Hold the incomplete body until the client test exits.
                        (sync release-stalled-body)]
                       [(and (bytes? request) (regexp-match? #rx#"^GET /stall-headers " request))
                        ;; TLS has completed and the full request was received.
                        ;; Do not send any response headers; wait for cleanup.
                        (sync never-evt)]
                       [else
                        (write-bytes #"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc" out)])
                     (flush-output out))
                   (lambda () (close-input-port in) (close-output-port out))))
               (loop)))))
        (dynamic-wind
          void
          (lambda ()
            (define dest (p "artifact"))
            (define (download host ca)
              (download-artifact! (format "https://~a:~a/artifact" host port) dest
                                  #:size 3
                                  #:sha256 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                                  #:maximum-bytes 3 #:total-timeout-seconds 10
                                  #:trusted-ca-file ca))
            (check-equal? (download "localhost" (p "server.pem")) dest)
            (check-equal? (file->bytes dest) #"abc")
            (check-exn #rx"(?i:certificate|verify|hostname)" (lambda () (download "localhost" (p "other.pem"))))
            (check-exn #rx"(?i:certificate|verify|hostname)" (lambda () (download "127.0.0.1" (p "server.pem"))))
            (check-equal? (file->bytes dest) #"abc")
            (define (download-cli host ca)
              (run-cli (vector "download" (format "https://~a:~a/artifact" host port)
                               (path->string dest) "3"
                               "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                               "3" "--ca-file" (path->string ca))))
            (display-to-file "previous" dest #:exists 'replace)
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (download-cli "localhost" (p "other.pem"))))
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (download-cli "127.0.0.1" (p "server.pem"))))
            (check-equal? (file->bytes dest) #"previous")
            (download-cli "localhost" (p "server.pem"))
            (check-equal? (file->bytes dest) #"abc")
            ;; Explicit deadline exercises the connection worker on the
            ;; successful TLS path, and again at each HTTPS redirect hop.
            (define (bounded-download route [seconds 10])
              (download-artifact! (format "https://localhost:~a/~a" port route) dest
                                  #:size 3
                                  #:sha256 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                                  #:maximum-bytes 3 #:connect-timeout-seconds seconds
                                  #:stall-timeout-seconds 20 #:total-timeout-seconds 30
                                  #:trusted-ca-file (p "server.pem")))
            (display-to-file "previous" dest #:exists 'replace)
            (check-equal? (bounded-download "artifact") dest)
            (check-equal? (file->bytes dest) #"abc")
            (display-to-file "previous" dest #:exists 'replace)
            (check-equal? (bounded-download "redirect") dest)
            (check-equal? (file->bytes dest) #"abc")
            (display-to-file "previous" dest #:exists 'replace)
            (check-exn #rx"HTTPS" (lambda () (bounded-download "downgrade")))
            (check-equal? (file->bytes dest) #"previous")
            ;; Selected artifacts enforce the same header policy as sidecars,
            ;; with the signed size (not the configured ceiling) as cap.
            (define before (directory-list root))
            (define validated 0)
            (define reports '())
            (define (signed-download route #:size [size 3])
              (download-artifact! (format "https://localhost:~a/~a" port route) dest
                                  #:size size #:sha256 release-digest
                                  #:maximum-bytes 8 #:connect-timeout-seconds 10
                                  #:total-timeout-seconds 30
                                  #:trusted-ca-file (p "server.pem")
                                  #:validate (lambda (_) (set! validated (add1 validated)))
                                  #:on-progress (lambda (n) (set! reports (cons n reports)))))
            (define (artifact-failure reason [operation 'download-artifact!])
              (lambda (e)
                (and (exn:fail:waybill:transfer? e)
                     (eq? operation (exn:fail:waybill:transfer-operation e))
                     (eq? reason (exn:fail:waybill:transfer-reason e))
                     (not (retryable-transfer-failure? e)))))
            (for ([route (in-list '("duplicate-length" "unexpected-encoding"
                                   "ambiguous-framing" "unsupported-transfer"))])
              (check-exn (artifact-failure 'response-framing)
                         (lambda () (signed-download route))))
            (check-exn (artifact-failure 'byte-limit)
                       (lambda () (signed-download "artifact" #:size 2)))
            (check-exn (artifact-failure 'size-mismatch)
                       (lambda () (signed-download "empty")))
            (check-equal? reports '())
            (check-equal? validated 0)
            (check-exn (artifact-failure 'size-mismatch 'verify-artifact!)
                       (lambda () (signed-download "truncated")))
            (check-equal? validated 0)
            (check-equal? (file->bytes dest) #"previous")
            (check-equal? (directory-list root) before)
            (for ([route (in-list '("artifact" "chunked" "close-delimited" "redirect"))])
              (set! reports '())
              (check-equal? (signed-download route) dest)
              (check-equal? (file->bytes dest) #"abc")
              (check-equal? (reverse reports) '(0 3)))
            (check-equal? validated 4)
            (display-to-file "previous" dest #:exists 'replace)
            (check-equal? (directory-list root) before)
            (define (fetch route #:limit [limit 3] #:host [host "localhost"]
                           #:ca [ca (p "server.pem")])
              (fetch-https-bytes (format "https://~a:~a/~a" host port route)
                                 #:maximum-bytes limit #:trusted-ca-file ca))
            (define fetched (fetch "artifact"))
            (check-equal? fetched #"abc")
            (check-true (immutable? fetched))
            (check-equal? (fetch "artifact" #:limit 4) #"abc")
            (check-equal? (fetch "empty") #"")
            (check-equal? (fetch "redirect") #"abc")
            (check-equal? (fetch "chunked") #"abc")
            (check-equal? (fetch "close-delimited") #"abc")
            (define (metadata-failure reason)
              (lambda (e)
                (and (exn:fail:waybill:transfer? e)
                     (eq? 'fetch-https-bytes (exn:fail:waybill:transfer-operation e))
                     (eq? reason (exn:fail:waybill:transfer-reason e)))))
            (check-exn (metadata-failure 'response-length-mismatch)
                       (lambda () (fetch "truncated")))
            (for ([route (in-list '("duplicate-length" "unexpected-encoding"
                                     "ambiguous-framing" "unsupported-transfer"))])
              (check-exn (metadata-failure 'response-framing)
                         (lambda () (fetch route))))
            (define retry-statuses '())
            (check-equal?
             (call-with-transfer-retry
              (lambda () (fetch "retry-once"))
              #:initial-delay-seconds 0
              #:on-retry (lambda (number failure delay)
                           (set! retry-statuses
                                 (cons (list number
                                             (exn:fail:waybill:transfer-http-status failure)
                                             delay) retry-statuses))))
             #"abc")
            (check-equal? retry-requests 2)
            (check-equal? retry-statuses '((1 502 0)))
            (check-equal?
             (call-with-transfer-retry
              (lambda () (fetch "service-retry"))
              #:initial-delay-seconds 0
              #:on-retry
              (lambda (_number failure delay)
                (check-equal? (exn:fail:waybill:transfer-http-status failure) 503)
                (check-equal? (exn:fail:waybill:transfer-retry-after failure) 0)
                (check-equal? delay 0)))
             #"abc")
            (check-equal? service-retry-requests 2)
            (define no-retry-count 0)
            (for ([route (in-list '("missing" "bad-retry" "no-retry-header"))]
                  [status (in-list '(404 502 503))])
              (check-exn (lambda (e)
                           (and (exn:fail:waybill:transfer? e)
                                (equal? status (exn:fail:waybill:transfer-http-status e))
                                (not (retryable-transfer-failure? e))))
                         (lambda ()
                           (call-with-transfer-retry
                            (lambda () (set! no-retry-count (add1 no-retry-count))
                                       (fetch route))
                            #:initial-delay-seconds 0))))
            (check-equal? no-retry-count 3)
            ;; A valid server delay larger than the local budget is not
            ;; shortened, even if another attempt would otherwise fit.
            (define rate-count 0)
            (check-exn
             (lambda (e)
               (and (retryable-transfer-failure? e)
                    (equal? 429 (exn:fail:waybill:transfer-http-status e))
                    (equal? 60 (exn:fail:waybill:transfer-retry-after e))))
             (lambda ()
               (call-with-transfer-retry
                (lambda () (set! rate-count (add1 rate-count)) (fetch "rate-limit"))
                #:initial-delay-seconds 0 #:maximum-delay-seconds 2
                #:on-retry (lambda _ (error 'test "must not retry early")))))
            (check-equal? rate-count 1)
            (define digest "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            (define (fetch-file route #:limit [limit 3] #:sha [sha digest]
                                #:validate [validate void] #:progress [progress void]
                                #:validate-headers [validate-headers void]
                                #:cancel [cancel #f])
              (fetch-https-file! (format "https://localhost:~a/~a" port route) dest
                                 #:maximum-bytes limit #:sha256 sha
                                 #:validate validate #:on-progress progress
                                 #:validate-headers validate-headers
                                 #:cancel-evt cancel #:trusted-ca-file (p "server.pem")))
            (define file-reports '())
            (check-equal? (fetch-file "artifact" #:progress
                                      (lambda (n) (set! file-reports (cons n file-reports)))) dest)
            (check-equal? (reverse file-reports) '(0 3))
            (check-equal? (file->bytes dest) #"abc")
            (check-equal? (fetch-file "close-delimited") dest)
            (check-equal? (fetch-file "chunked") dest)
            (check-equal? (fetch-file "redirect") dest)
            (check-equal? (fetch-file "empty" #:sha #f) dest)
            (check-equal? (file->bytes dest) #"")
            (display-to-file "previous" dest #:exists 'replace)
            (define (file-failure reason)
              (lambda (e)
                (and (exn:fail:waybill:transfer? e)
                     (eq? 'fetch-https-file! (exn:fail:waybill:transfer-operation e))
                     (eq? reason (exn:fail:waybill:transfer-reason e)))))
            ;; Header policy is additional to framing and precedes body progress.
            (define header-calls 0)
            (define (reject-html headers)
              (set! header-calls (add1 header-calls))
              (check-true (andmap immutable? headers))
              (not (ormap (lambda (h)
                            (regexp-match? #rx#"^(?i:content-type):[ \t]*(?i:text/html)" h))
                          headers)))
            (define (unexpected-callback _)
              (error 'test "body progress or staged validation must not run"))
            (check-exn (file-failure 'validation-rejected)
                       (lambda ()
                         (fetch-file "html-sidecar" #:sha #f
                                     #:validate-headers reject-html
                                     #:progress unexpected-callback
                                     #:validate unexpected-callback)))
            (check-equal? header-calls 1)
            (check-equal? (file->bytes dest) #"previous")
            (check-equal? (directory-list root) before)
            (check-exn (file-failure 'response-framing)
                       (lambda ()
                         (fetch-file "duplicate-length" #:validate-headers unexpected-callback)))
            (define header-error (exn:fail "header policy error" (current-continuation-marks)))
            (check-exn (lambda (e) (eq? e header-error))
                       (lambda ()
                         (fetch-file "artifact" #:validate-headers (lambda (_) (raise header-error)))))
            (check-exn exn:fail:contract?
                       (lambda () (fetch-file "artifact" #:validate-headers (lambda () #t))))
            (check-equal? (file->bytes dest) #"previous")
            (check-equal? (directory-list root) before)
            (check-equal? (fetch-file "html-redirect" #:validate-headers reject-html) dest)
            (check-equal? header-calls 2)
            (check-equal? (file->bytes dest) #"abc")
            ;; Default policy remains neutral with respect to media type.
            (check-equal? (fetch-file "html-sidecar") dest)
            (display-to-file "previous" dest #:exists 'replace)
            (check-exn (file-failure 'response-length-mismatch)
                       (lambda () (fetch-file "truncated" #:sha #f)))
            (for ([route (in-list '("duplicate-length" "unexpected-encoding"
                                     "ambiguous-framing" "unsupported-transfer"))])
              (check-exn (file-failure 'response-framing)
                         (lambda () (fetch-file route #:sha #f))))
            (check-exn (file-failure 'byte-limit) (lambda () (fetch-file "artifact" #:limit 2)))
            (check-exn (file-failure 'byte-limit) (lambda () (fetch-file "close-delimited" #:limit 2)))
            (check-exn (file-failure 'digest-mismatch) (lambda () (fetch-file "artifact" #:sha (make-string 64 #\0))))
            (check-exn (file-failure 'validation-rejected)
                       (lambda () (fetch-file "artifact" #:sha #f #:validate (lambda (_) #f))))
            (check-exn (file-failure 'http-status) (lambda () (fetch-file "missing")))
            (check-exn (file-failure 'url-policy) (lambda () (fetch-file "downgrade")))
            (check-exn (file-failure 'cancelled)
                       (lambda () (fetch-file "artifact" #:cancel (semaphore-peek-evt (make-semaphore 1)))))
            (check-equal? (file->bytes dest) #"previous")
            (check-equal? (directory-list root) before)
            (check-exn #rx"fetch-https-bytes: response exceeds permitted byte limit"
                       (lambda () (fetch "artifact" #:limit 2)))
            (check-exn (lambda (e)
                         (and (exn:fail:waybill:transfer? e)
                              (eq? 'fetch-https-bytes (exn:fail:waybill:transfer-operation e))
                              (eq? 'http-status (exn:fail:waybill:transfer-reason e))
                              (equal? 404 (exn:fail:waybill:transfer-http-status e))
                              (regexp-match? #rx"fetch-https-bytes: unexpected HTTP status: 404"
                                             (exn-message e))))
                       (lambda () (fetch "missing")))
            (check-exn #rx"HTTPS" (lambda () (fetch "downgrade")))
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (fetch "artifact" #:ca (p "other.pem"))))
            (check-exn #rx"(?i:certificate|verify|hostname)"
                       (lambda () (fetch "artifact" #:host "127.0.0.1")))
            (check-equal? (directory-list root) before)
            ;; The event mode uses the original command and trust inputs.
            ;; A full byte count is progress, not proof of validation.
            (define (download-events sha)
              (define out (open-output-bytes))
              (define err (open-output-bytes))
              (define status
                (parameterize ([current-output-port out] [current-error-port err])
                  (run-cli (vector "--json-events" "download"
                                   (format "https://localhost:~a/artifact" port)
                                   (path->string dest) "3" sha "3"
                                   "--ca-file" (path->string (p "server.pem"))))))
              (check-equal? (get-output-bytes err) #"")
              (define in (open-input-bytes (get-output-bytes out)))
              (define records
                (for/list ([line (in-lines in)]) (string->jsexpr line)))
              (check-equal? (map (lambda (r) (hash-ref r 'event)) records)
                            '("download-progress" "download-progress" "result"))
              (check-equal? (map (lambda (r) (hash-ref r 'schema_version)) records)
                            '(1 1 1))
              (check-equal? (map (lambda (r) (hash-ref r 'bytes_received)) (take records 2))
                            '(0 3))
              (check-equal? (map (lambda (r) (hash-ref r 'expected_bytes)) (take records 2))
                            '(3 3))
              (values status (list-ref records 2)))
            (define-values (event-failure failed-event)
              (download-events (make-string 64 #\0)))
            (check-equal? event-failure 3)
            (check-false (hash-ref failed-event 'ok))
            (check-equal? (hash-ref (hash-ref failed-event 'error) 'code) "digest-mismatch")
            (check-equal? (file->bytes dest) #"previous")
            (define-values (event-success successful-event)
              (download-events digest))
            (check-equal? event-success 0)
            (check-true (hash-ref successful-event 'ok))
            (check-equal? (file->bytes dest) #"abc")
            (display-to-file "previous" dest #:exists 'replace)
            (check-equal? (directory-list root) before)
            ;; Exercise a complete signed release against the same local TLS
            ;; endpoint. Keep authentication outside the retry boundary.
            (define release-dir (make-temporary-file "signed-release-~a" 'directory root))
            (dynamic-wind
              void
              (lambda ()
                (define manifest-url (format "https://localhost:~a/release/manifest.json" port))
                (define (metadata url)
                  (call-with-transfer-retry
                   (lambda ()
                     (fetch-https-bytes url #:maximum-bytes 65536
                                        #:trusted-ca-file (p "server.pem")
                                        #:total-timeout-seconds 10))
                   #:maximum-attempts 2 #:initial-delay-seconds 0))
                (define parses 0)
                (define (authenticate raw)
                  (verify-ed25519-envelope
                   (open-input-bytes raw)
                   (lambda (key) (and (equal? key "fixture-key") release-public))
                   (lambda (payload)
                     (set! parses (add1 parses))
                     (bytes->jsexpr payload))
                   #:maximum-bytes 65536))
                (check-exn #rx"verification failed"
                           (lambda ()
                             (authenticate
                              (metadata (release-sibling-url manifest-url "tampered.json")))))
                (check-equal? parses 0)
                (check-equal? release-artifact-requests 0)
                (define feed (authenticate (metadata manifest-url)))
                (check-equal? manifest-requests 2)
                (check-equal? parses 1)
                (check-true
                 (update-eligible? #:application-id "fixture.app"
                                    #:feed-application-id (hash-ref feed 'id)
                                    #:channel 'stable
                                    #:feed-channel (string->symbol (hash-ref feed 'channel))
                                    #:current-version "1.0.0"
                                    #:version (hash-ref feed 'version)
                                    #:minimum-version (hash-ref feed 'minimum)
                                    #:rollout-bucket 30 #:rollout (hash-ref feed 'rollout)))
                (define chosen
                  (select-artifact (hash-ref feed 'artifacts)
                                   #:platform 'fixture #:architecture 'x64
                                   #:artifact-platform
                                   (lambda (a) (string->symbol (hash-ref a 'platform)))
                                   #:artifact-architecture
                                   (lambda (a) (string->symbol (hash-ref a 'arch)))))
                (check-equal? (hash-ref chosen 'filename) "artifact.bin")
                (define sig-file (build-path release-dir "artifact.sig"))
                (define binary-file (build-path release-dir "candidate"))
                (check-equal?
                 (fetch-https-file! (release-sibling-url manifest-url "artifact.sig") sig-file
                                    #:maximum-bytes 64 #:sha256 #f
                                    #:trusted-ca-file (p "server.pem")
                                    #:total-timeout-seconds 10)
                 sig-file)
                (define (download-release signature)
                  (download-artifact!
                   (release-sibling-url manifest-url (hash-ref chosen 'filename))
                   binary-file #:size (hash-ref chosen 'size)
                   #:sha256 (hash-ref chosen 'sha256)
                   #:maximum-bytes 3 #:trusted-ca-file (p "server.pem")
                   #:total-timeout-seconds 10
                   #:validate (lambda (candidate)
                                (ed:verify (file->bytes candidate) signature release-public))))
                (display-to-file "previous" binary-file)
                (check-exn
                 (lambda (e)
                   (and (exn:fail:waybill:transfer? e)
                        (eq? 'validation-rejected (exn:fail:waybill:transfer-reason e))))
                 (lambda () (download-release (ed:sign #"wrong" release-seed))))
                (check-equal? (file->string binary-file) "previous")
                (check-equal? (download-release (file->bytes sig-file)) binary-file)
                (check-equal? (file->bytes binary-file) release-body)
                (check-equal? release-artifact-requests 2)
                (check-equal? (sort (map path->string (directory-list release-dir)) string<?)
                              '("artifact.sig" "candidate"))
                ;; Continue from the authenticated download to the Agent
                ;; transaction boundary. The product owns feed parsing,
                ;; release selection, trusted metadata and quiescence.
                (define (put-bytes path bytes)
                  (call-with-output-file path (lambda (out) (write-bytes bytes out))
                    #:mode 'binary #:exists 'replace))
                (define (invoke args expected #:mode [mode "--json"])
                  (define out (open-output-bytes))
                  (define err (open-output-bytes))
                  (define status
                    (parameterize ([current-output-port out] [current-error-port err])
                      (run-cli (list->vector (cons mode args)))))
                  (check-equal? status expected)
                  (check-equal? (get-output-bytes err) #"")
                  (define in (open-input-bytes (get-output-bytes out)))
                  (define record (read-json in))
                  (check-true (eof-object? (read-json in)))
                  (check-equal? (hash-ref record 'schema_version) 1)
                  (check-equal? (hash-ref record 'ok) (= status 0))
                  (when (equal? mode "--json-events")
                    (check-equal? (hash-ref record 'event) "result"))
                  (hash-ref record (if (= status 0) 'result 'error)))
                (define envelope-file (build-path release-dir "manifest.json"))
                (define public-file (build-path release-dir "trusted.pub"))
                (put-bytes envelope-file release-manifest)
                (put-bytes public-file release-public)
                (define envelope-args
                  (list "verify-envelope" (path->string envelope-file) "fixture-key"
                        (path->string public-file) "65536"))
                (check-true (hash-ref (invoke envelope-args 0) 'verified))
                (put-bytes envelope-file invalid-manifest)
                (check-equal? (hash-ref (invoke envelope-args 3) 'code) "envelope-rejected")
                (put-bytes envelope-file release-manifest)
                (define installed (build-path release-dir "installed"))
                (define installed-path (path->string installed))
                (define old-digest "cba06b5736faf67e54b07b561eae94395e774c517a7d910a54369e1263ccfbd4")
                (put-bytes installed #"old")
                (define replace-args
                  (list "install-file" (path->string binary-file) installed-path
                        (number->string (hash-ref chosen 'size)) (hash-ref chosen 'sha256)
                        "quiescent" "3" old-digest))
                ;; The test Racket executable is a trusted fixture, never
                ;; an executable selected from the downloaded release.
                (define exe
                  (path->complete-path
                   (or (find-executable-path "racket")
                       (error 'release-fixture "Racket executable not found"))))
                (define exe-sha
                  (call-with-input-file exe
                    (lambda (in)
                      (apply string-append
                             (for/list ([b (in-bytes (sha256-bytes in))])
                               (define h (number->string b 16))
                               (if (= (string-length h) 1) (string-append "0" h) h))))
                    #:mode 'binary))
                (define (probe-args expression)
                  (list "--probe" (path->string exe) (number->string (file-size exe))
                        exe-sha "15" "-e" expression))
                (check-equal?
                 (hash-ref (invoke (append replace-args (probe-args "(exit 7)")) 4
                                   #:mode "--json-events") 'code)
                 "health-probe-failed")
                (check-equal? (file->bytes installed) #"old")
                (check-equal? (file->bytes binary-file) release-body)
                (define (status)
                  (invoke (list "update-status" installed-path) 0))
                (check-false (hash-ref (status) 'file_transaction_present))
                ;; A successful probe sees the installed candidate before
                ;; commit; product restart remains explicitly caller-owned.
                (check-true
                 (hash-ref
                  (invoke
                   (append replace-args
                           (probe-args "(exit (if (equal? (call-with-input-file \"installed\" (lambda (p) (read-bytes 3 p))) #\"abc\") 0 1))"))
                   0 #:mode "--json-events")
                  'health_probe_passed))
                (check-equal? (file->bytes installed) release-body)
                (check-false (hash-ref (status) 'file_transaction_present))
                ;; Simulate the filesystem state of a later interrupted
                ;; replacement, not a retained historical version.
                (define backup (path-add-extension installed #".waybill-old" #"."))
                (define pending (path-add-extension installed #".waybill-pending" #"."))
                (rename-file-or-directory installed backup)
                (put-bytes installed #"bad")
                (put-bytes pending #"replace")
                (check-true (hash-ref (status) 'file_transaction_present))
                (define (recover digest)
                  (list "recover-file" installed-path "quiescent" "3" digest))
                (check-equal? (hash-ref (invoke (recover old-digest) 3) 'code)
                              "digest-mismatch")
                (check-equal? (file->bytes backup) release-body)
                (check-equal? (file->bytes installed) #"bad")
                (check-equal? (hash-ref (invoke (recover (hash-ref chosen 'sha256)) 0) 'outcome)
                              "rolled-back")
                (check-equal? (file->bytes installed) release-body)
                (check-false (hash-ref (status) 'file_transaction_present))
                (check-equal?
                 (hash-ref (invoke (list "uninstall-file" installed-path "3"
                                         (hash-ref chosen 'sha256) "quiescent") 0)
                           'outcome)
                 "removed")
                (check-false (file-exists? installed))
                (check-false (hash-ref (status) 'file_transaction_present))
                (check-equal? (file->bytes binary-file) release-body)
                (check-equal? release-artifact-requests 2))
              (lambda () (delete-directory/files release-dir)))
            (check-equal? (directory-list root) before)
            (dynamic-wind
              void
              (lambda ()
                (check-exn #rx"fetch-https-bytes: download stalled"
                           (lambda ()
                             (fetch-https-bytes (format "https://localhost:~a/stall-body" port)
                                                #:maximum-bytes 3
                                                #:connect-timeout-seconds 5
                                                #:stall-timeout-seconds 0.5
                                                #:total-timeout-seconds 10
                                                #:trusted-ca-file (p "server.pem")))))
              (lambda () (semaphore-post release-stalled-body)))
            ;; The stall handler must be last: its server connection is
            ;; intentionally held open until this fixture is torn down.
            (check-exn #rx"connection/response header deadline exceeded"
                       (lambda () (bounded-download "stall-headers" 2)))
            (check-equal? (file->bytes dest) #"previous")
            (check-equal? (directory-list root) before))
          (lambda () (kill-thread worker) (ssl-close listener))))
      (lambda () (delete-directory/files root)))))

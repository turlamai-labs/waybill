#lang racket/base

;; Transfer primitives adapted from Rivet (MIT), revision 36954cb1f19cf28bd0fb7b53696d81db5a55365e.
(require racket/file racket/path racket/port racket/string net/url net/http-client openssl racket/async-channel
         "private/retry-after.rkt")
(provide receive-artifact! verify-artifact! download-artifact!
         fetch-https-bytes fetch-https-file!
         exn:fail:waybill:transfer?
         exn:fail:waybill:transfer-operation
         exn:fail:waybill:transfer-reason
         exn:fail:waybill:transfer-http-status
         exn:fail:waybill:transfer-retry-after
         retryable-transfer-failure? call-with-transfer-retry)

;; Deliberate protocol, limit and integrity failures have stable machine
;; readable reasons. Do not infer causes of arbitrary native exceptions or
;; wrap caller callbacks: their existing exception contracts still apply.
(struct exn:fail:waybill:transfer exn:fail (operation reason http-status retry-after)
  #:transparent)

(define (transfer-error who reason status message . args)
  (raise (exn:fail:waybill:transfer
          (format "~a: ~a" who (apply format message args))
          (current-continuation-marks)
          who reason status #f)))

(define (http-transfer-error who code headers)
  (raise (exn:fail:waybill:transfer
          (format "~a: unexpected HTTP status: ~a" who code)
          (current-continuation-marks)
          who (if code 'http-status 'invalid-http-status) code
          (parse-retry-after headers))))

;; The event must remain ready after cancellation (e.g. semaphore-peek-evt).
;; Do not consume a one-shot message or break a caller-owned thread.
(define (check-cancel-event who event)
  (unless (or (not event) (evt? event))
    (raise-argument-error who "(or/c #f evt?)" event))
  ;; An event can produce zero, one or several synchronization values.
  ;; Readiness, not its payload or arity, is the cancellation signal.
  (if event (handle-evt event (lambda _ 'cancelled)) never-evt))

(define (raise-cancelled who)
  (transfer-error who 'cancelled #f "transfer cancelled"))

(define (check-cancelled! who event)
  (when (sync/timeout 0 event)
    (raise-cancelled who)))

(define (wait-transfer-result who total result cancel)
  (define outcome (sync/timeout/enable-break total result cancel))
  (when (eq? outcome 'cancelled) (raise-cancelled who))
  (check-cancelled! who cancel)
  outcome)

(define (finite-positive-real? value)
  (and (real? value) (positive? value) (< value +inf.0)))

(define (check-transfer-timeouts who stall total)
  (unless (finite-positive-real? stall)
    (raise-argument-error who "finite-positive-real?" stall))
  (unless (or (not total) (finite-positive-real? total))
    (raise-argument-error who "(or/c #f finite-positive-real?)" total)))

(define (wait-for-download-bytes! in buffer
                                  #:stall-seconds stall-seconds
                                  #:total-deadline total-deadline
                                  #:cancel-event cancel)
  ;; Blocks until at least one byte is available, the peer reaches EOF, the
  ;; stall deadline passes, or the total deadline fires. Returns the byte
  ;; count, eof, 'stall, or 'total respectively.
  ;; handle-evt normalizes the peek completion to a single value regardless
  ;; of how many values the underlying event produces.
  (define ready
    (sync/timeout stall-seconds
                  (handle-evt
                   (peek-bytes-avail!-evt (make-bytes 4) 0 #f in)
                   (lambda (_peeked) 'ready))
                  total-deadline cancel))
  (cond
    [(or (eq? ready 'cancelled) (sync/timeout 0 cancel)) 'cancelled]
    [(not ready) 'stall]
    [(eq? ready total-deadline) 'total]
    [else
     (define count (read-bytes-avail! buffer in))
     count]))

(define (copy-limited! in out limit
                       #:who [who 'copy-limited!]
                       #:on-progress [on-progress void]
                       #:progress-every [progress-every 1]
                       #:stall-seconds [stall-seconds 60]
                       #:total-seconds [total-seconds #f]
                       #:cancel-event [cancel never-evt])
  ;; Report the initial zero and the final byte count. Intermediate reports are
  ;; separated by at least progress-every bytes so fast links do not flood UI
  ;; pollers. This helper stays private; download-update is the public contract.
  ;; A stalled peer (no bytes for stall-seconds) and an optional total deadline
  ;; raise instead of parking the backend serve thread forever.
  (define buffer (make-bytes 65536))
  (define total-deadline
    (and total-seconds
         (alarm-evt (+ (current-inexact-monotonic-milliseconds) (* total-seconds 1000)) #t)))
  (on-progress 0)
  (let loop ([total 0] [last-reported 0])
    (define count
      (wait-for-download-bytes! in buffer
                                #:stall-seconds stall-seconds
                                #:total-deadline
                                (or total-deadline never-evt)
                                #:cancel-event cancel))
    (cond
      [(eq? count 'cancelled) (raise-cancelled who)]
      [(eq? count 'stall)
       (transfer-error who 'stall-timeout #f "download stalled: no bytes for ~a seconds" stall-seconds)]
      [(eq? count 'total)
       (transfer-error who 'total-timeout #f "download exceeded its ~a second total deadline" total-seconds)]
      [(eof-object? count)
       (unless (= last-reported total) (on-progress total))
       total]
      [else
       (define next (+ total count))
       (when (> next limit)
         (transfer-error who 'byte-limit #f "response exceeds permitted byte limit"))
       (write-bytes buffer out 0 count)
       (when (>= (- next last-reported) progress-every)
         (on-progress next)
         (set! last-reported next))
       (loop next last-reported)])))


;; The caller authenticates metadata and supplies the framework-specific
;; signature verifier. No manifest or installation policy belongs here.
(define (artifact-sha256 path)
    (call-with-input-file path
      (lambda (in)
        (apply string-append
               (for/list ([b (in-bytes (sha256-bytes in))])
                 (define h (number->string b 16))
                 (if (= (string-length h) 1) (string-append "0" h) h))))
      #:mode 'binary))

(define (verify-artifact! path size digest #:validate [validate void])
  (unless (= (file-size path) size)
    (transfer-error 'verify-artifact! 'size-mismatch #f "artifact size does not match authenticated metadata"))
  (define actual (artifact-sha256 path))
  (unless (string-ci=? actual digest)
    (transfer-error 'verify-artifact! 'digest-mismatch #f "artifact SHA-256 does not match authenticated metadata"))
  (when (eq? (validate path) #f)
    (transfer-error 'verify-artifact! 'validation-rejected #f "caller rejected artifact"))
  path)

(define (receive-artifact! in destination
                           #:size size #:sha256 digest
                           #:maximum-bytes maximum
                           #:validate [validate void]
                           #:on-progress [progress void]
                           #:progress-every [progress-every #f]
                           #:stall-timeout-seconds [stall 60]
                           #:total-timeout-seconds [total #f]
                           #:cancel-evt [cancel-evt #f])
  (define cancel (check-cancel-event 'receive-artifact! cancel-evt))
  (check-transfer-timeouts 'receive-artifact! stall total)
  (unless (and (exact-nonnegative-integer? size)
               (exact-nonnegative-integer? maximum) (<= size maximum))
    (transfer-error 'receive-artifact! 'invalid-size-limit #f "artifact size exceeds configured limit or is invalid"))
  (unless (and (string? digest) (regexp-match? #px"^[0-9a-fA-F]{64}$" digest))
    (raise-argument-error 'receive-artifact! "64-digit SHA-256 hex string" digest))
  (unless (or (not progress-every) (exact-positive-integer? progress-every))
    (raise-argument-error 'receive-artifact! "(or/c #f exact-positive-integer?)" progress-every))
  (check-cancelled! 'receive-artifact! cancel)
  (define target (path->complete-path destination))
  (make-parent-directory* target)
  (define temporary #f)
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! temporary (make-temporary-file "waybill-artifact-~a" #f (path-only target))))
      (call-with-output-file temporary
        #:exists 'truncate/replace #:mode 'binary
        (lambda (out)
          (copy-limited! in out size #:who 'receive-artifact!
                         #:on-progress progress
                         #:progress-every (or progress-every (max 1 (quotient size 100)))
                         #:stall-seconds stall #:total-seconds total
                         #:cancel-event cancel)))
      (check-cancelled! 'receive-artifact! cancel)
      (verify-artifact! temporary size digest #:validate validate)
      (check-cancelled! 'receive-artifact! cancel)
      (rename-file-or-directory temporary target #t)
      destination)
    (lambda ()
      (when (and temporary (file-exists? temporary))
        (delete-file temporary)))))

;; Require HTTPS at every hop, including relative redirects. Use a verifying
;; TLS context rather than the http-client boolean SSL convenience mode.
(define (make-download-context trusted-ca-file)
  (cond
    [trusted-ca-file
     ;; Explicit trust is scoped to this download, never global. Do not
     ;; disable certificate or hostname verification for private CAs.
     (define context (ssl-make-client-context 'auto))
     (ssl-load-verify-root-certificates! context trusted-ca-file)
     (ssl-set-verify! context #t)
     (ssl-set-verify-hostname! context #t)
     (ssl-seal-context! context)
     context]
    [else (ssl-secure-client-context)]))

;; The outer download custodian owns the worker and all connections.
;; A per-hop deadline covers DNS, TCP, TLS and response headers, independently
;; of body stall detection. On failure the outer owner closes all resources.
(define (call-with-connection-deadline seconds thunk who)
  (cond
    [(not seconds) (thunk)]
    [else
     (define ready (make-async-channel))
     (thread
      (lambda ()
        (with-handlers ([exn? (lambda (e) (async-channel-put ready (cons 'error e)))])
          (call-with-values thunk
            (lambda results (async-channel-put ready (cons 'ok results)))))))
     (define outcome (sync/timeout/enable-break seconds ready))
     (unless outcome
       (transfer-error who 'connect-timeout #f "connection/response header deadline exceeded (~a seconds)" seconds))
     (if (eq? (car outcome) 'error)
         (raise (cdr outcome))
         (apply values (cdr outcome)))]))

(define (call-with-https-response url-string consume context connect [remaining 10]
                                  #:who [who 'download-artifact!])
  (define u (string->url url-string))
  (unless (and (equal? (url-scheme u) "https") (url-host u)
               (not (url-user u)))
    (transfer-error who 'url-policy #f (if (eq? who 'download-artifact!)
                   "artifact URL must use HTTPS without userinfo"
                   "URL must use HTTPS without userinfo")))
  (define-values (conn status headers in)
    (call-with-connection-deadline
     connect
     (lambda ()
       (define conn (http-conn-open (url-host u) #:port (or (url-port u) 443)
                                    #:ssl? context))
       (define-values (status headers in)
         (http-conn-sendrecv! conn
          (url->string (struct-copy url u [scheme #f] [host #f] [port #f]
                                    [user #f] [fragment #f]))
          #:headers '("User-Agent: Waybill/1" "Accept-Encoding: identity")
          #:content-decode '()))
       (values conn status headers in))
     who))
  (define next
    (dynamic-wind
      void
      (lambda ()
        (dynamic-wind
          void
          (lambda ()
            (define m (regexp-match #rx#"^HTTP/[0-9.]+[ ]+([0-9][0-9][0-9])" status))
            (define code (and m (string->number (bytes->string/latin-1 (cadr m)))))
            (cond
              [(memv code '(301 302 303 307 308))
               (unless (positive? remaining)
                 (transfer-error who 'redirect-limit code "redirect limit exceeded"))
               (define location
                 (for/or ([h (in-list headers)])
                   (define match (regexp-match #rx#"^(?i:location):[ \t]*(.*)$" h))
                   (and match (string-trim (bytes->string/latin-1 (cadr match))))))
               (unless location (transfer-error who 'redirect-location code "redirect lacks Location"))
               (url->string (combine-url/relative u location))]
              [(equal? code 200)
               (consume in headers)
               #f]
              [else (http-transfer-error who code headers)]))
          (lambda () (close-input-port in))))
      (lambda () (http-conn-close! conn))))
  (when next
    (call-with-https-response next consume context connect (sub1 remaining) #:who who)))

(define (download-artifact! url destination
                            #:size size #:sha256 digest #:maximum-bytes maximum
                            #:validate [validate void] #:on-progress [progress void]
                            #:progress-every [progress-every #f]
                            #:stall-timeout-seconds [stall 60]
                            #:total-timeout-seconds [total 1800]
                            #:trusted-ca-file [trusted-ca-file #f]
                            #:connect-timeout-seconds [connect #f]
                            #:cancel-evt [cancel-evt #f])
  (define cancel (check-cancel-event 'download-artifact! cancel-evt))
  (unless (or (not connect) (finite-positive-real? connect))
    (raise-argument-error 'download-artifact! "(or/c #f finite-positive-real?)" connect))
  (check-transfer-timeouts 'download-artifact! stall total)
  (unless (or (not progress-every) (exact-positive-integer? progress-every))
    (raise-argument-error 'download-artifact! "(or/c #f exact-positive-integer?)" progress-every))
  (unless (and (exact-nonnegative-integer? size)
               (exact-nonnegative-integer? maximum) (<= size maximum))
    (transfer-error 'download-artifact! 'invalid-size-limit #f "artifact size exceeds configured limit or is invalid"))
  (unless (and (string? digest) (regexp-match? #px"^[0-9a-fA-F]{64}$" digest))
    (raise-argument-error 'download-artifact! "64-digit SHA-256 hex string" digest))
  (unless (or (not trusted-ca-file) (path-string? trusted-ca-file))
    (raise-argument-error 'download-artifact! "(or/c #f path-string?)" trusted-ca-file))
  (check-cancelled! 'download-artifact! cancel)
  (define context (make-download-context trusted-ca-file))
  (check-cancelled! 'download-artifact! cancel)
  (call-with-staged-download!
   'download-artifact! url destination context connect total cancel
   (lambda (in headers staged)
     ;; Apply the same response-header policy as metadata/sidecar fetches.
     ;; The signed size is the effective cap; an accepted body must also
     ;; match that size, so a declared length must equal it.
     (define length (response-length 'download-artifact! headers size))
     (when (and length (< length size))
       (transfer-error 'download-artifact! 'size-mismatch #f
                       "artifact size does not match authenticated metadata"))
     (receive-artifact! in staged #:size size #:sha256 digest
                        #:maximum-bytes maximum #:validate validate
                        #:on-progress progress #:progress-every progress-every
                        #:stall-timeout-seconds stall #:total-timeout-seconds total))))

(define (call-with-staged-download! who url destination context connect total cancel consume)
  ;; The caller owns staging and final placement. The network worker may
  ;; be terminated by its custodian, but cannot publish the destination.
  (define target (path->complete-path destination))
  (make-parent-directory* target)
  (define staging #f)
  (define owner (make-custodian))
  (define result (make-async-channel))
  (dynamic-wind
    void
    (lambda ()
      (parameterize-break #f
        (set! staging (make-temporary-file "waybill-download-~a" 'directory
                                          (path-only target))))
      (define staged (build-path staging "artifact"))
      (parameterize ([current-custodian owner])
        (thread
         (lambda ()
           (with-handlers ([exn? (lambda (e) (async-channel-put result (cons 'error e)))])
             (call-with-https-response
              url
              (lambda (in headers) (consume in headers staged))
              context connect #:who who)
             (async-channel-put result (cons 'ok staged))))))
      (define outcome (wait-transfer-result who total result cancel))
      (unless outcome (transfer-error who 'total-timeout #f "download deadline exceeded"))
      (when (eq? (car outcome) 'error) (raise (cdr outcome)))
      (custodian-shutdown-all owner)
      (check-cancelled! who cancel)
      (rename-file-or-directory staged target #t)
      destination)
    (lambda ()
      (parameterize-break #f
        (custodian-shutdown-all owner)
        (when (and staging (directory-exists? staging))
          (delete-directory/files staging))))))

;; For small metadata whose authenticated size/digest are not known yet.
;; Transport is authenticated by TLS; returned bytes are not a verified
;; manifest or artifact. The caller must authenticate and parse separately.
(define (fetch-https-bytes url
                           #:maximum-bytes maximum
                           #:connect-timeout-seconds [connect 10]
                           #:stall-timeout-seconds [stall 10]
                           #:total-timeout-seconds [total 30]
                           #:trusted-ca-file [trusted-ca-file #f]
                           #:cancel-evt [cancel-evt #f])
  (define cancel (check-cancel-event 'fetch-https-bytes cancel-evt))
  (unless (string? url)
    (raise-argument-error 'fetch-https-bytes "string?" url))
  (unless (exact-positive-integer? maximum)
    (raise-argument-error 'fetch-https-bytes "exact-positive-integer?" maximum))
  (for ([seconds (in-list (list connect stall total))])
    (unless (and (real? seconds) (positive? seconds) (< seconds +inf.0))
      (raise-argument-error 'fetch-https-bytes "finite-positive-real?" seconds)))
  (unless (or (not trusted-ca-file) (path-string? trusted-ca-file))
    (raise-argument-error 'fetch-https-bytes "(or/c #f path-string?)" trusted-ca-file))
  (check-cancelled! 'fetch-https-bytes cancel)
  (define context (make-download-context trusted-ca-file))
  (check-cancelled! 'fetch-https-bytes cancel)
  (define owner (make-custodian))
  (define result (make-async-channel))
  (dynamic-wind
    void
    (lambda ()
      (parameterize ([current-custodian owner])
        (thread
         (lambda ()
           (with-handlers ([exn? (lambda (e) (async-channel-put result (cons 'error e)))])
             (define out (open-output-bytes))
             (call-with-https-response
              url
              (lambda (in headers)
                (define length (response-length 'fetch-https-bytes headers maximum))
                (define count
                  (copy-limited! in out maximum #:who 'fetch-https-bytes
                                 #:progress-every maximum #:stall-seconds stall))
                (check-response-length! 'fetch-https-bytes length count))
              context connect #:who 'fetch-https-bytes)
             (async-channel-put result (cons 'ok (bytes->immutable-bytes (get-output-bytes out))))))))
      (define outcome (wait-transfer-result 'fetch-https-bytes total result cancel))
      (unless outcome (transfer-error 'fetch-https-bytes 'total-timeout #f "fetch deadline exceeded"))
      (if (eq? (car outcome) 'error)
          (raise (cdr outcome))
          (cdr outcome)))
    (lambda ()
      (parameterize-break #f (custodian-shutdown-all owner)))))

;; Content-Length describes transport framing, not authenticated metadata.
;; Reject ambiguous or nonidentity framing rather than treating it as trust.
(define (response-length who headers maximum)
  (define (header-values pattern)
    (for/list ([h (in-list headers)]
               #:do [(define m (regexp-match pattern h))]
               #:when m)
      (string-trim (bytes->string/latin-1 (cadr m)))))
  (define lengths (header-values #rx#"^(?i:content-length):(.*)$"))
  (define encodings (header-values #rx#"^(?i:content-encoding):(.*)$"))
  (define transfer-encodings (header-values #rx#"^(?i:transfer-encoding):(.*)$"))
  (unless (or (null? encodings)
              (and (null? (cdr encodings)) (string-ci=? (car encodings) "identity")))
    (transfer-error who 'response-framing #f "unsupported Content-Encoding"))
  (when (and (pair? lengths) (pair? transfer-encodings))
    (transfer-error who 'response-framing #f "ambiguous response framing"))
  (unless (or (null? transfer-encodings)
              (and (null? (cdr transfer-encodings))
                   (string-ci=? (car transfer-encodings) "chunked")))
    (transfer-error who 'response-framing #f "unsupported Transfer-Encoding"))
  (cond
    [(null? lengths) #f]
    [(and (null? (cdr lengths)) (regexp-match? #px"^[0-9]+$" (car lengths)))
     (define length (string->number (car lengths)))
     (when (> length maximum)
       (transfer-error who 'byte-limit #f "response exceeds permitted byte limit"))
     length]
    [else (transfer-error who 'response-framing #f "invalid Content-Length")]))

(define (check-response-length! who length count)
  (when (and length (not (= count length)))
    (transfer-error who 'response-length-mismatch #f
                    "response length does not match Content-Length")))

;; For sidecars or release files without a signed size. The required digest
;; option makes the absence of an independently trusted digest explicit.
(define (fetch-https-file! url destination
                           #:maximum-bytes maximum #:sha256 digest
                           #:validate-headers [validate-headers void]
                           #:validate [validate void]
                           #:on-progress [progress void]
                           #:progress-every [progress-every 65536]
                           #:connect-timeout-seconds [connect 10]
                           #:stall-timeout-seconds [stall 60]
                           #:total-timeout-seconds [total 1800]
                           #:trusted-ca-file [trusted-ca-file #f]
                           #:cancel-evt [cancel-evt #f])
  (define who 'fetch-https-file!)
  (define cancel (check-cancel-event who cancel-evt))
  (unless (string? url)
    (raise-argument-error who "string?" url))
  (unless (exact-positive-integer? maximum)
    (raise-argument-error who "exact-positive-integer?" maximum))
  (unless (or (not digest) (and (string? digest) (regexp-match? #px"^[0-9a-fA-F]{64}$" digest)))
    (raise-argument-error who "(or/c #f 64-digit SHA-256 hex string)" digest))
  (unless (exact-positive-integer? progress-every)
    (raise-argument-error who "exact-positive-integer?" progress-every))
  (for ([seconds (in-list (list connect stall total))])
    (unless (finite-positive-real? seconds)
      (raise-argument-error who "finite-positive-real?" seconds)))
  (unless (or (not trusted-ca-file) (path-string? trusted-ca-file))
    (raise-argument-error who "(or/c #f path-string?)" trusted-ca-file))
  (unless (and (procedure? validate-headers) (procedure-arity-includes? validate-headers 1))
    (raise-argument-error who "header validator procedure accepting one argument" validate-headers))
  (unless (and (procedure? validate) (procedure-arity-includes? validate 1))
    (raise-argument-error who "procedure accepting one argument" validate))
  (unless (and (procedure? progress) (procedure-arity-includes? progress 1))
    (raise-argument-error who "procedure accepting one argument" progress))
  (check-cancelled! who cancel)
  (define context (make-download-context trusted-ca-file))
  (check-cancelled! who cancel)
  (call-with-staged-download!
   who url destination context connect total cancel
   (lambda (in headers staged)
     (define length (response-length who headers maximum))
     ;; Product-specific header policy is additive to mandatory framing.
     (when (eq? (validate-headers (map bytes->immutable-bytes headers)) #f)
       (transfer-error who 'validation-rejected #f "caller rejected response headers"))
     (define count
       (call-with-output-file staged
         #:exists 'error #:mode 'binary
         (lambda (out)
           (copy-limited! in out maximum #:who who
                          #:on-progress progress #:progress-every progress-every
                          #:stall-seconds stall))))
     (check-response-length! who length count)
     (when (and digest (not (string-ci=? digest (artifact-sha256 staged))))
       (transfer-error who 'digest-mismatch #f "artifact SHA-256 does not match authenticated metadata"))
     (when (eq? (validate staged) #f)
       (transfer-error who 'validation-rejected #f "caller rejected artifact")))))

;; Conservative, opt-in retry policy. No guessing from exception messages.
;; Never ignore an invalid server delay or shorten a valid one.
(define (retryable-transfer-failure? value)
  (and (exn:fail:waybill:transfer? value)
       (case (exn:fail:waybill:transfer-reason value)
         [(connect-timeout stall-timeout total-timeout) #t]
         [(http-status)
          (define status (exn:fail:waybill:transfer-http-status value))
          (define delay (exn:fail:waybill:transfer-retry-after value))
          (cond
            [(eq? delay 'invalid) #f]
            [(memv status '(408 502 504)) #t]
            [(memv status '(429 503)) (exact-nonnegative-integer? delay)]
            [else #f])]
         [else #f])))

(define (finite-nonnegative-real? value)
  (and (real? value) (>= value 0) (< value +inf.0)))

;; The thunk must perform a fresh, bounded, repeatable transfer only.
;; Authentication and installation belong outside this retry boundary.
(define (call-with-transfer-retry attempt
                                  #:maximum-attempts [maximum-attempts 3]
                                  #:initial-delay-seconds [initial-delay 0.25]
                                  #:maximum-delay-seconds [maximum-delay 2]
                                  #:cancel-evt [cancel-evt #f]
                                  #:on-retry [on-retry void])
  (define who 'call-with-transfer-retry)
  (unless (and (procedure? attempt) (procedure-arity-includes? attempt 0))
    (raise-argument-error who "procedure accepting zero arguments" attempt))
  (unless (exact-positive-integer? maximum-attempts)
    (raise-argument-error who "exact-positive-integer?" maximum-attempts))
  (unless (finite-nonnegative-real? initial-delay)
    (raise-argument-error who "finite-nonnegative-real?" initial-delay))
  (unless (and (finite-nonnegative-real? maximum-delay)
               (<= initial-delay maximum-delay))
    (raise-argument-error who "finite nonnegative delay >= initial delay" maximum-delay))
  (unless (and (procedure? on-retry) (procedure-arity-includes? on-retry 3))
    (raise-argument-error who "procedure accepting three arguments" on-retry))
  (define cancel (check-cancel-event who cancel-evt))
  (let loop ([number 1] [delay initial-delay])
    (check-cancelled! who cancel)
    (with-handlers ([retryable-transfer-failure?
                     (lambda (failure)
                       (define requested (exn:fail:waybill:transfer-retry-after failure))
                       (define wait (if (exact-nonnegative-integer? requested)
                                        (max requested delay)
                                        delay))
                       (if (or (>= number maximum-attempts) (> wait maximum-delay))
                           (raise failure)
                           (begin
                             (check-cancelled! who cancel)
                             (on-retry number failure wait)
                             (when (sync/timeout/enable-break wait cancel)
                               (raise-cancelled who))
                             (loop (add1 number)
                                   (min maximum-delay (* 2 delay))))))])
      ;; Do not turn completed success into cancellation after publication.
      (attempt))))

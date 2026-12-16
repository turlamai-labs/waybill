#lang racket/base

(module+ test
  (require rackunit racket/file racket/system
           waybill/install/journaled-update)

  ;; An actual process is terminated at a published lifecycle boundary.
  ;; No Racket exception handler, dynamic-wind cleanup or synthetic marker
  ;; can stand in for the OS releasing the killed process's advisory lock.
  (define racket-exe
    (or (find-executable-path "racket")
        (find-executable-path "racket.exe")
        (error 'journaled-process-test "Racket executable is not on PATH")))
  (define child-source #<<CHILD
#lang racket/base
(require waybill/install/journaled-update)
(define args (current-command-line-arguments))
(define kind (string->symbol (vector-ref args 0)))
(define boundary (string->symbol (vector-ref args 1)))
(define source (vector-ref args 2))
(define target (vector-ref args 3))
(define (pause-at phase)
  (lambda (_)
    (when (eq? phase boundary)
      (displayln "ready")
      (flush-output)
      (sync never-evt))
    #t))
((if (eq? kind 'file) apply-journaled-file-update!
     apply-journaled-directory-update!)
 source target
 #:stop (pause-at 'stop)
 #:check (lambda (_) #t)
 #:health-check (pause-at 'install)
 #:restart (pause-at 'restart))
CHILD
    )
  (define (approve . _) #t)
  (define (unexpected . _) (error 'journaled-process-test "unexpected callback"))
  (define (write-version! kind path version)
    (if (eq? kind 'file)
        (display-to-file version path)
        (begin (make-directory path)
               (display-to-file version (build-path path "version")))))
  (define (version-at kind path)
    (file->string (if (eq? kind 'file) path (build-path path "version"))))
  (define root (make-temporary-file "waybill-process-recovery-~a" 'directory))
  (dynamic-wind
    void
    (lambda ()
      (define child (build-path root "child.rkt"))
      (display-to-file child-source child)
      (for* ([kind '(file directory)] [phase '(stop install restart)])
        (test-case
         (format "hard process termination: ~a / ~a" kind phase)
         (define case-dir (make-temporary-file "case-~a" 'directory root))
         (define source (build-path case-dir "prepared"))
         (define target (build-path case-dir "app"))
         (write-version! kind source "new")
         (write-version! kind target "old")
         (define-values (proc stdout stdin stderr)
           (subprocess #f #f #f racket-exe
                       (path->string child) (symbol->string kind)
                       (symbol->string phase) (path->string source)
                       (path->string target)))
         (define ready (make-channel))
         (define reader
           (thread (lambda () (channel-put ready (read-line stdout 'any)))))
         (define (kill-and-confirm!)
           (when (eq? (subprocess-status proc) 'running)
             (subprocess-kill proc #t))
           (unless (sync/timeout 30 proc)
             (error 'journaled-process-test "child did not terminate"))
           (subprocess-wait proc))
         (dynamic-wind
           void
           (lambda ()
             (unless (equal? (sync/timeout 30 ready) "ready")
               (error 'journaled-process-test "child did not reach requested phase"))
             (check-equal? (pending-update-phase target) (cons kind phase))
             (check-equal? (version-at kind target)
                           (if (eq? phase 'stop) "old" "new"))
             (check-exn #rx"lifecycle is locked"
                        (lambda ()
                          (recover-journaled-update! target
                            #:quiesce unexpected #:reconcile unexpected)))
             ;; Force termination, not a break or graceful exit.
             (kill-and-confirm!)
             (check-not-equal? (subprocess-status proc) 0)
             (define expected-result (if (eq? phase 'install) 'rolled-back 'clean))
             (define expected-version (if (eq? phase 'restart) "new" "old"))
             (define quiesce-count 0)
             (define reconcile-count 0)
             (define (quiesce p observed-phase)
               (set! quiesce-count (add1 quiesce-count))
               (check-equal? observed-phase phase)
               #t)
             (define (reconcile p observed-phase result)
               (set! reconcile-count (add1 reconcile-count))
               (check-equal? observed-phase phase)
               (check-equal? result expected-result)
               (check-equal? (version-at kind p) expected-version)
               ;; First attempt deliberately rejects; the second must retain
               ;; the same persisted filesystem recovery result.
               (= reconcile-count 2))
             (check-exn #rx"not reconciled"
                        (lambda ()
                          (recover-journaled-update! target
                            #:quiesce quiesce #:reconcile reconcile)))
             (check-equal? (pending-update-phase target) (cons kind phase))
             (check-equal? (recover-journaled-update! target
                             #:quiesce quiesce #:reconcile reconcile)
                           'reconciled)
             (check-equal? quiesce-count 2)
             (check-equal? reconcile-count 2)
             (check-equal? (version-at kind target) expected-version)
             (check-false (pending-update-phase target))
             (check-equal? (recover-journaled-update! target
                             #:quiesce unexpected #:reconcile unexpected)
                           'clean)
             ;; The advisory lock persists; no raw transaction artifacts remain.
             (check-equal?
              (sort (map path->string (directory-list case-dir)) string<?)
              (if (or (eq? kind 'file) (eq? phase 'stop))
                  '("app" "app.waybill-lock" "prepared")
                  '("app" "app.waybill-lock"))))
           (lambda ()
             (kill-and-confirm!)
             (kill-thread reader)
             (close-input-port stdout)
             (close-output-port stdin)
             (close-input-port stderr))))))
    (lambda () (delete-directory/files root))))

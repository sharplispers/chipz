;;;; stream.lisp -- gray stream wrappers for INFLATE

(in-package :chipz)

(eval-when (:compile-toplevel :load-toplevel)
  #-chipz-gray-streams
  (error "gray streams are not supported in this lisp implementation"))

;;; portability definitions

#+ecl
(eval-when (:compile-toplevel :load-toplevel :execute)
  (gray::redefine-cl-functions))

#+(or cmu abcl)
(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :gray-streams))

;;; TRIVIAL-GRAY-STREAMS has it, we might as well, too...
#+allegro
(eval-when (:compile-toplevel :load-toplevel :execute)
  (unless (fboundp 'excl:stream-write-string)
    (require "streamc.fasl")))

#+miser
(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "miser-gray"))

#+dotcl
(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "dotcl-gray"))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defvar *binary-input-stream-class*
     #+lispworks 'stream:fundamental-binary-input-stream
     #+sbcl 'sb-gray:fundamental-binary-input-stream
     #+openmcl 'gray:fundamental-binary-input-stream
     #+cmu 'ext:fundamental-binary-input-stream
     #+allegro 'excl:fundamental-binary-input-stream
     #+clisp 'gray:fundamental-binary-input-stream
     #+ecl 'gray:fundamental-binary-input-stream
     #+clasp 'gray:fundamental-binary-input-stream
     #+cl-amiga 'gray:fundamental-binary-input-stream
     #+miser 'miser-gray:fundamental-binary-input-stream
     #+dotcl 'dotcl-gray:fundamental-binary-input-stream
     #+(or genera abcl) 'gray-streams:fundamental-binary-input-stream)

  (defvar *stream-read-byte-function*
     #+lispworks 'stream:stream-read-byte
     #+sbcl 'sb-gray:stream-read-byte
     #+openmcl 'gray:stream-read-byte
     #+cmu 'ext:stream-read-byte
     #+allegro 'excl:stream-read-byte
     #+clisp 'gray:stream-read-byte
     #+ecl 'gray:stream-read-byte
     #+clasp 'gray:stream-read-byte
     #+cl-amiga 'gray:stream-read-byte
     #+miser 'miser-gray:stream-read-byte
     #+dotcl 'dotcl-gray:stream-read-byte
     #+(or genera abcl) 'gray-streams:stream-read-byte)

  (defvar *stream-read-sequence-function*
     #+lispworks 'stream:stream-read-sequence
     #+sbcl 'sb-gray:stream-read-sequence
     #+openmcl 'ccl:stream-read-vector
     #+cmu 'ext:stream-read-sequence
     #+allegro 'excl:stream-read-sequence
     #+clisp 'gray:stream-read-byte-sequence
     #+ecl 'gray:stream-read-sequence
     #+clasp 'gray:stream-read-sequence
     ;; cl-amiga's Gray streams expose STREAM-READ-SEQUENCE with the
     ;; trivial-gray-streams lambda list (stream sequence start end &key);
     ;; CL:READ-SEQUENCE dispatches to it for Gray streams, so DEFINE-STREAM-
     ;; READ-SEQUENCE below installs a real bulk decompress method.
     #+cl-amiga 'gray:stream-read-sequence
     #+miser 'miser-gray:stream-read-sequence
     #+dotcl 'dotcl-gray:stream-read-sequence
     #+(or genera abcl) 'gray-streams:stream-read-sequence)

  ;; CL:LISTEN on a Gray stream calls this generic.  NIL where the
  ;; implementation is not listed: DECOMPRESSING-STREAM then keeps the
  ;; implementation's default LISTEN.
  (defvar *stream-listen-function*
    #+lispworks 'stream:stream-listen
    #+sbcl 'sb-gray:stream-listen
    #+openmcl 'gray:stream-listen
    #+cmu 'ext:stream-listen
    #+allegro 'excl:stream-listen
    #+clisp 'gray:stream-listen
    #+ecl 'gray:stream-listen
    #+clasp 'gray:stream-listen
    #+cl-amiga (find-symbol "STREAM-LISTEN" "GRAY")
    #+miser 'miser-gray:stream-listen
    #+dotcl 'dotcl-gray:stream-listen
    #+(or genera abcl) 'gray-streams:stream-listen
    #-(or lispworks sbcl openmcl cmu allegro clisp ecl clasp cl-amiga miser
          dotcl genera abcl)
    nil)
) ; EVAL-WHEN

;;; READ-SEQUENCE

(defmacro define-stream-read-sequence (specializer &body body)
  (let ((definition
          `(cond
             ((not (typep seq 'simple-octet-vector))
                (call-next-method))
              (t
                (let ((end (or end (length seq))))
                  ,@body)))))

    #+(or cmu sbcl allegro ecl clasp genera miser abcl dotcl)
    `(defmethod #.*stream-read-sequence-function* ((stream ,specializer) seq &optional (start 0) end)
       ,definition)

    #+(or lispworks openmcl)
    `(defmethod #.*stream-read-sequence-function* ((stream ,specializer) seq start end)
       ,definition)

    ;; cl-amiga's GRAY:STREAM-READ-SEQUENCE has the trivial-gray-streams
    ;; lambda list: (stream sequence start end &key).
    #+cl-amiga
    `(defmethod #.*stream-read-sequence-function* ((stream ,specializer) seq start end &key)
       ,definition)

    #+clisp
    `(defmethod #.*stream-read-sequence-function* ((stream ,specializer) seq
                                                   &optional (start 0) end
                                                   ,(gensym "no-hang")
                                                   ,(gensym "interactive"))
       ,definition)))

;;; class definition

(defclass decompressing-stream (#.*binary-input-stream-class*)
  ((wrapped-stream :initarg :stream :reader wrapped-stream)
   (dstate :initarg :dstate :reader dstate)
   (dfun :initarg :dfun :reader dfun)
   (input-buffer :initform (make-array 4096 :element-type '(unsigned-byte 8))
                 :reader input-buffer)
   (input-buffer-index :initform 0 :accessor input-buffer-index)
   (input-buffer-n-bytes :initform 0 :accessor input-buffer-n-bytes)
   (output-buffer :initform (make-array 4096 :element-type '(unsigned-byte 8))
                  :reader output-buffer)
   (output-buffer-index :initform 0 :accessor output-buffer-index)
   (output-buffer-n-bytes :initform 0 :accessor output-buffer-n-bytes)))

;;; constructors
(defun make-decompressing-stream (format stream)
  (multiple-value-bind (state dfun)
      (ecase format
        ((:deflate :zlib :gzip deflate zlib gzip)
         (values (make-inflate-state format) #'%inflate))
        ((:bzip2 bzip2)
         (values (make-bzip2-state) #'%bzip2-decompress)))
    (make-instance 'decompressing-stream
                   :stream stream
                   :dstate state
                   :dfun dfun)))


;;; stream management

(defun output-available-p (stream)
  (/= (output-buffer-index stream) (output-buffer-n-bytes stream)))

(defun input-available-p (stream)
  (/= (input-buffer-index stream) (input-buffer-n-bytes stream)))

;;; Reading what the source has ready.  A decompressing stream over a
;;; pipe or a socket must not wait for a full input buffer: a sender
;;; that flushes one compressed block and then pauses (a server pushing
;;; events) would hold back the data it already sent until the next
;;; block, or the end of the stream, filled the buffer.

(defun regular-file-stream-p (stream)
  "True when STREAM reads a regular file, which never blocks."
  (and (typep stream 'file-stream)
       (ignore-errors (file-length stream))
       t))

(defun listen-supported-p (stream)
  "True unless STREAM is a Gray stream on which LISTEN signals an error:
one with no LISTEN method, or with only a default method that does not
work on a binary stream."
  (or (not (typep stream *binary-input-stream-class*))
      ;; The value is used so that the call is not optimized away.
      (handler-case (or (listen stream) t)
        (error () nil))))

(defun read-ready-input (stream buffer)
  "Fill BUFFER from STREAM with what it can supply without waiting for
more than the first octet: wait for one octet (or the end of STREAM),
then take more only while LISTEN is true.  A regular file, or a Gray
stream on which LISTEN does not work, is read with READ-SEQUENCE as
before.  Return the number of octets read, 0 at the end of STREAM."
  (cond ((or (regular-file-stream-p stream)
             (not (listen-supported-p stream)))
         (read-sequence buffer stream))
        (t
         (let ((byte (read-byte stream nil nil))
               (end (length buffer))
               (index 0))
           (when byte
             (setf (aref buffer index) byte)
             (incf index)
             (loop while (and (< index end) (listen stream))
                   do (let ((byte (read-byte stream nil nil)))
                        (unless byte
                          (loop-finish))
                        (setf (aref buffer index) byte)
                        (incf index))))
           index))))

(defun refill-stream-input-buffer (stream)
  (with-slots (input-buffer wrapped-stream
                            input-buffer-index input-buffer-n-bytes)
      stream
    (let ((n-bytes-read (read-ready-input wrapped-stream input-buffer)))
      (setf input-buffer-index 0 input-buffer-n-bytes n-bytes-read)
      #+nil
      (format *trace-output* "index: ~D | n-bytes ~D~%"
              input-buffer-index input-buffer-n-bytes)
      (values))))

(defun refill-stream-output-buffer (stream)
  (unless (input-available-p stream)
    (refill-stream-input-buffer stream))
  (multiple-value-bind (bytes-read bytes-output)
      (funcall (the function (dfun stream))
               (dstate stream)
               (input-buffer stream)
               (output-buffer stream)
                :input-start (input-buffer-index stream)
                :input-end (input-buffer-n-bytes stream))
    (setf (output-buffer-index stream) 0
          (output-buffer-n-bytes stream) bytes-output
          (input-buffer-index stream) (+ (input-buffer-index stream) bytes-read))
    (assert (<= (input-buffer-index stream) (input-buffer-n-bytes stream)))))


;;; methods

(defun read-and-decompress-byte (stream)
  (flet ((maybe-done ()
           (when (output-available-p stream)
             (return-from read-and-decompress-byte
               (aref (output-buffer stream)
                     (prog1 (output-buffer-index stream)
                       (incf (output-buffer-index stream))))))))
    ;; several input buffers may be used up before output is available
    ;; => read-byte should refill "something" while at all possible,
    ;; like read-sequence already does.
    (loop initially (maybe-done)
          do (refill-stream-output-buffer stream)
             (maybe-done)
             ;; Stop at the end of the compressed data, even if octets follow.
             (when (dstate-done (dstate stream))
               (return :eof))
             (unless (input-available-p stream)
               (refill-stream-input-buffer stream))
             ;; If we didn't refill, then we must be all done.
             (unless (input-available-p stream)
               (finish-dstate (dstate stream))
               (return :eof)))))

(defun copy-existing-output (stream seq start end)
  (declare (type simple-octet-vector seq))
  (let ((amount (min (- end start)
                     (- (output-buffer-n-bytes stream)
                        (output-buffer-index stream)))))
    (replace seq (output-buffer stream)
             :start1 start :end1 end
             :start2 (output-buffer-index stream)
             :end2 (output-buffer-n-bytes stream))
    (incf (output-buffer-index stream) amount)
    (+ start amount)))

(define-stream-read-sequence decompressing-stream
  (unless (typep seq 'simple-octet-vector)
    (return-from #.*stream-read-sequence-function* (call-next-method)))
  (loop initially (when (output-available-p stream)
                    (setf start (copy-existing-output stream seq
                                                      start end)))
     while (< start end)
     ;; Stop at the end of the compressed data, even if octets follow.
     until (dstate-done (dstate stream))
     do (unless (input-available-p stream)
          (refill-stream-input-buffer stream))
       ;; If we didn't refill, then we must be all done.
       (unless (input-available-p stream)
         (finish-dstate (dstate stream))
         (loop-finish))
       ;; Decompress directly into the user-provided buffer.
       (multiple-value-bind (bytes-read bytes-output)
           (funcall (the function (dfun stream))
                    (dstate stream)
                    (input-buffer stream)
                    seq
                    :input-start (input-buffer-index stream)
                    :input-end (input-buffer-n-bytes stream)
                    :output-start start
                    :output-end end)
         (incf (input-buffer-index stream) bytes-read)
         (incf start bytes-output))
     finally (return start)))

(defmethod #.*stream-read-byte-function* ((stream decompressing-stream))
  (read-and-decompress-byte stream))

;;; LISTEN

(defun decode-ready-input (stream)
  "Decode input that is there without waiting into the empty output
buffer: what is left in the input buffer, else what the wrapped stream
has ready.  Return false when there is none or it made no progress."
  (unless (input-available-p stream)
    (unless (and (listen-supported-p (wrapped-stream stream))
                 (listen (wrapped-stream stream)))
      (return-from decode-ready-input nil))
    (refill-stream-input-buffer stream)
    (unless (input-available-p stream)
      (return-from decode-ready-input nil)))
  (let ((index (input-buffer-index stream)))
    (refill-stream-output-buffer stream)
    (or (output-available-p stream)
        (/= index (input-buffer-index stream)))))

(defun listen-decompressing-stream (stream)
  (loop
    (cond ((output-available-p stream) (return t))
          ((not (decode-ready-input stream)) (return nil)))))

(macrolet ((define-stream-listen ()
             (when *stream-listen-function*
               `(defmethod ,*stream-listen-function* ((stream decompressing-stream))
                  (listen-decompressing-stream stream)))))
  (define-stream-listen))

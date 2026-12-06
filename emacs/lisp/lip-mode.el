;;; lip-mode.el --- Major mode for the LIP language
;;; -*- lexical-binding: t; -*-

;; Version: 0.2
;; Package-Requires: ((emacs "30.1"))
;; Keywords: languages

;;; Commentary:
;;
;; Self-contained editing support for LIP, using only Emacs built-ins:
;; font-lock, syntax-propertize, syntax-ppss indentation,
;; completion-at-point, imenu, defun navigation and editorconfig.
;;
;;   (add-to-list 'load-path "/path/to/dir")
;;   (require 'lip-mode)
;;
;; Comments start with #.  Triple-quoted strings are real string regions
;; and their contents are never reindented.

;;; Code:

(defgroup lip nil
  "Editing support for the LIP language."
  :group 'languages
  :prefix "lip-")

(defcustom lip-indent-offset 2
  "Indentation width used by `lip-mode'."
  :type 'natnum
  :safe #'natnump)

(defcustom lip-fill-column 100
  "Preferred line width in LIP buffers."
  :type 'natnum
  :safe #'natnump)

;;;; Vocabulary

(defconst lip--keywords
  '("import" "as" "flow" "fn" "return" "if" "else" "match" "for" "in"
    "parallel" "break" "continue" "with" "next" "effect" "perform"
    "export" "void")
  "LIP keywords.")

(defconst lip--constants '("true" "false" "null")
  "LIP constants.")

(defconst lip--builtins
  '("claim" "len" "str" "range" "map" "fold" "fail" "concat" "slice"
    "keys" "has" "put" "split" "parse_number")
  "LIP built-in functions.")

(defconst lip--native-helpers '("native_data" "native_release")
  "LIP native helper functions.")

(defconst lip--types
  '("any" "bool" "number" "string" "list" "object" "function"
    "effect" "void" "null")
  "LIP type names.")

(defconst lip--templates
  '(("flow"             "flow Main() -> any {" "  return null" "}")
    ("fn"               "fn name(value: number) -> number {" "  value" "}")
    ("if"               "if condition {" "  result = true" "} else {" "  result = false" "}")
    ("for"              "for item in items {" "  result = item" "}")
    ("carry"            "total = for item in items with acc = 0 {" "  next acc + item" "}")
    ("claimfor"         "results = claim()" "for item in items parallel {" "  results <+ item" "}")
    ("match"            "match value {" "  null => 0," "  _ => 1" "}")
    ("import"           "import lip \"lib/module.lip\" as module")
    ("perform"          "result = perform effect module.operation()")
    ("perform-proposal" "result = perform proposal")
    ("slice"            "items[0:null:1]")
    ("reverse"          "items[::-1]")
    ("indices"          "items[[0, -1]]")
    ("snapshot"         "seen = perform effect claim.snapshot(\"facts\")")
    ("native-data"      "snapshot = native_data(resource)")
    ("native-release"   "native_release(resource)")
    ("export"           "export answer: number = 42")
    ("text"             "\"\"\"" "" "\"\"\""))
  "Templates for `lip-insert-template'.  Each entry is (NAME LINE...).")

(rx-define lip--ident (seq (any alpha "_") (* (any alnum "_"))))

;;;; Syntax

(defvar lip-mode-syntax-table
  (let ((st (make-syntax-table)))
    (modify-syntax-entry ?# "<" st)
    (modify-syntax-entry ?\n ">" st)
    (modify-syntax-entry ?\" "\"" st)
    (modify-syntax-entry ?\\ "\\" st)
    (modify-syntax-entry ?\( "()" st)
    (modify-syntax-entry ?\) ")(" st)
    (modify-syntax-entry ?\[ "(]" st)
    (modify-syntax-entry ?\] ")[" st)
    (modify-syntax-entry ?\{ "(}" st)
    (modify-syntax-entry ?\} "){" st)
    (modify-syntax-entry ?_ "w" st)
    ;; In the standard table many of these are symbol constituents,
    ;; which would make `a+b' or `x=null' a single symbol.
    (dolist (ch '(?+ ?- ?* ?/ ?% ?= ?< ?> ?! ?& ?| ?~ ?^ ?? ?: ?. ?, ?\'))
      (modify-syntax-entry ch "." st))
    st)
  "Syntax table for `lip-mode'.")

(defun lip--syntax-stringify ()
  "Turn the triple quote just matched into a string fence, if appropriate."
  (let* ((beg (match-beginning 0))
         (end (match-end 0))
         (ppss (save-excursion (syntax-ppss beg)))
         (in-string (nth 3 ppss)))
    (cond
     ((nth 4 ppss) nil)                 ; inside a comment
     ((nth 5 ppss)                      ; first quote is escaped
      (goto-char (1+ beg)))
     ((characterp in-string) nil)       ; inside an ordinary "..." string
     ((null in-string)                  ; opening delimiter
      (put-text-property beg (1+ beg) 'syntax-table (string-to-syntax "|")))
     (t                                 ; closing delimiter: fence on last quote
      (put-text-property (1- end) end 'syntax-table (string-to-syntax "|"))))))

(defconst lip--syntax-propertize-function
  (syntax-propertize-rules
   ((rx "\"\"\"") (0 (ignore (lip--syntax-stringify)))))
  "Syntax propertizer for LIP triple-quoted strings.")

;;;; Font lock

(defconst lip--type-annotation-re
  (rx (or ":" "->") (* blank)
      (group (regexp (regexp-opt lip--types 'symbols)) (? "?")))
  "Type after `:' or `->'.  Group 1 is the type, including optional `?'.")

(defconst lip--operator-re
  (regexp-opt '("<+" "->" "=>" "==" "!=" "<=" ">=" "&&" "||" "|>" "**" "//" "*/"
                "+" "-" "*" "/" "%" "<" ">" "=" "!" "?"))
  "LIP operators.")

(defun lip--match-type-annotation (limit)
  "Font-lock matcher for type annotations up to LIMIT.
Skips strings, comments and slice expressions such as items[0:null]."
  (let (found)
    (while (and (not found)
                (re-search-forward lip--type-annotation-re limit t))
      (let* ((ppss (save-excursion
                     (save-match-data (syntax-ppss (match-beginning 0)))))
             (open (nth 1 ppss)))
        (unless (or (nth 8 ppss)
                    (and open (eq (char-after open) ?\[)))
          (setq found t))))
    found))

(defun lip--match-string-escape (limit)
  "Font-lock matcher for backslash escapes inside strings, up to LIMIT."
  (let (found)
    (while (and (not found)
                (re-search-forward (rx "\\" anychar) limit t))
      (when (nth 3 (save-excursion
                     (save-match-data (syntax-ppss (match-beginning 0)))))
        (setq found t)))
    found))

(defconst lip--font-lock-keywords
  `((,(rx symbol-start (or "fn" "flow") (+ blank) (group lip--ident))
     (1 'font-lock-function-name-face))
    (lip--match-type-annotation
     (1 'font-lock-type-face))
    (,(regexp-opt lip--keywords 'symbols)
     (0 'font-lock-keyword-face))
    (,(regexp-opt lip--constants 'symbols)
     (0 'font-lock-constant-face))
    (,(regexp-opt (append lip--builtins lip--native-helpers) 'symbols)
     (0 'font-lock-builtin-face))
    (,(rx bol (* blank) (? "export" (+ blank))
          (group lip--ident) (* blank)
          (or ":" (seq "=" (or (not (any "=>")) eol))))
     (1 'font-lock-variable-name-face))
    (,(rx symbol-start (group lip--ident) (* blank) "(")
     (1 'font-lock-function-call-face))
    (,(rx "." (group lip--ident) symbol-end)
     (1 'font-lock-property-use-face))
    (,(rx symbol-start (+ digit) (? "." (+ digit))
          (? (any "eE") (? (any "+-")) (+ digit))
          symbol-end)
     (0 'font-lock-number-face))
    (,lip--operator-re
     (0 'font-lock-operator-face))
    (lip--match-string-escape
     (0 'font-lock-escape-face t))
    (,(rx symbol-start (group (or "TODO" "FIXME" "XXX" "NOTE")) symbol-end)
     (1 'font-lock-warning-face prepend)))
  "Font-lock rules for `lip-mode'.")

;;;; Indentation

(defun lip--continuation-p ()
  "Non-nil if the previous line ends with a code-level backslash."
  (save-excursion
    (beginning-of-line)
    (unless (bobp)
      (backward-char)
      (and (eq (char-before) ?\\)
           (not (nth 8 (syntax-ppss (1- (point)))))))))

(defun lip--calculate-indentation ()
  "Return target column for the current line, or nil to leave it alone."
  (save-excursion
    (back-to-indentation)
    (let* ((closing (memq (char-after) '(?\) ?\] ?\})))
           (continued (lip--continuation-p))
           (ppss (syntax-ppss (line-beginning-position)))
           (open (nth 1 ppss)))
      (unless (nth 3 ppss)              ; inside a multiline string
        (+ (if open
               (save-excursion
                 (goto-char open)
                 (+ (current-indentation) (if closing 0 lip-indent-offset)))
             0)
           (if (and continued (not closing)) lip-indent-offset 0))))))

(defun lip-indent-line ()
  "Indent the current line as LIP code.
Lines inside multiline strings are left exactly as written."
  (interactive)
  (let ((target (lip--calculate-indentation)))
    (if (null target)
        'noindent
      (let ((offset (- (current-column) (current-indentation))))
        (indent-line-to (max 0 target))
        (when (> offset 0)
          (move-to-column (+ (current-indentation) offset)))))))

;;;; Completion

(defun lip--buffer-symbols ()
  "Identifiers occurring in code (not strings or comments) in this buffer."
  (let (found)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward (rx symbol-start lip--ident symbol-end) nil t)
        (unless (save-excursion
                  (save-match-data (nth 8 (syntax-ppss (match-beginning 0)))))
          (push (match-string-no-properties 0) found))))
    found))

(defun lip--completion-kind (cand)
  "Return the completion kind of candidate CAND."
  (cond ((member cand lip--keywords) 'keyword)
        ((member cand lip--constants) 'constant)
        ((member cand lip--types) 'class)
        ((or (member cand lip--builtins) (member cand lip--native-helpers))
         'function)
        (t 'variable)))

(defun lip-completion-at-point ()
  "Complete LIP keywords, builtins, types and buffer identifiers."
  (unless (nth 8 (syntax-ppss))
    (let ((bounds (bounds-of-thing-at-point 'symbol)))
      (list (or (car bounds) (point))
            (or (cdr bounds) (point))
            (delete-dups (append lip--keywords lip--constants lip--builtins
                                 lip--native-helpers lip--types
                                 (lip--buffer-symbols)))
            :exclusive 'no
            :company-kind #'lip--completion-kind))))

;;;; Templates

(defun lip-insert-template (name)
  "Insert LIP template NAME.
On a blank line the template replaces it; otherwise it goes on a new line."
  (interactive
   (list (completing-read "LIP template: " (mapcar #'car lip--templates) nil t)))
  (let ((lines (cdr (assoc name lip--templates))))
    (unless lines (user-error "Unknown LIP template: %s" name))
    (if (save-excursion (beginning-of-line) (looking-at-p "[ \t]*$"))
        (delete-region (line-beginning-position) (line-end-position))
      (end-of-line)
      (newline))
    (let ((beg (line-beginning-position)))
      (lip-indent-line)
      (let ((prefix (make-string (current-indentation) ?\s)))
        ;; Prefix every line so text inside strings lines up as well;
        ;; code lines are then normalised by `indent-region'.
        (insert (mapconcat #'identity lines (concat "\n" prefix))))
      (let ((end (point-marker)))
        (indent-region beg end)
        (if (string= name "text")
            (progn (goto-char beg) (forward-line 1) (end-of-line))
          (goto-char end))
        (set-marker end nil)))))

;;;; Mode

(defvar-keymap lip-mode-map
  :doc "Keymap for `lip-mode'."
  "C-c C-t" #'lip-insert-template)

(defconst lip--imenu-generic-expression
  `(("Flow"
     ,(rx bol (* blank) (? "export" (+ blank)) "flow" (+ blank) (group lip--ident))
     1)
    ("Function"
     ,(rx bol (* blank) (? "export" (+ blank)) "fn" (+ blank) (group lip--ident))
     1))
  "Imenu index patterns for `lip-mode'.")

(defconst lip--defun-prompt-regexp
  (rx (* blank) (? "export" (+ blank)) (or "fn" "flow") (+ blank)
      (* (not (any "{\n"))))
  "Text before the opening brace of a flow/fn, for defun navigation.")

;;;###autoload
(define-derived-mode lip-mode prog-mode "LIP"
  "Major mode for editing LIP source files.

\\{lip-mode-map}"
  :syntax-table lip-mode-syntax-table
  :group 'lip
  (setq-local comment-start "# ")
  (setq-local comment-end "")
  (setq-local comment-start-skip "#+[ \t]*")
  (setq-local indent-tabs-mode nil)
  (setq-local standard-indent lip-indent-offset)
  (setq-local fill-column lip-fill-column)
  (setq-local indent-line-function #'lip-indent-line)
  (setq-local electric-indent-chars (append "})]" electric-indent-chars))
  (setq-local syntax-propertize-function lip--syntax-propertize-function)
  (setq-local font-lock-defaults '(lip--font-lock-keywords))
  (setq-local defun-prompt-regexp lip--defun-prompt-regexp)
  (setq-local imenu-generic-expression lip--imenu-generic-expression)
  (setq-local require-final-newline mode-require-final-newline)
  (add-hook 'completion-at-point-functions #'lip-completion-at-point nil t))

(defvar editorconfig-indentation-alist)
(with-eval-after-load 'editorconfig
  (add-to-list 'editorconfig-indentation-alist '(lip-mode lip-indent-offset)))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.lip\\'" . lip-mode))


(provide 'lip-mode)
;;; lip-mode.el ends here


;;; init.el --- Personal configuration -*- lexical-binding: t; -*-

;;; Commentary:

;; Emacs 30 or newer.  Built-in facilities first, a handful of packages,
;; and Evil with a Space leader as a thin layer over ordinary Emacs
;; keymaps.  Own libraries live in lisp/; Customize writes to custom.el.

;;; Code:

(when (< emacs-major-version 30)
  (error "This configuration requires Emacs 30 or newer (running %s)"
         emacs-version))

(require 'subr-x)

;;;; Paths and packages

;; Only lisp/ goes on `load-path' -- never the configuration directory
;; itself, and never elpa/, which package.el manages on its own.
(add-to-list 'load-path (locate-user-emacs-file "lisp"))

(setq custom-file (locate-user-emacs-file "custom.el"))

;; Packages are activated before init.el, so there is no
;; `package-initialize' here.  This relies on early-init.el NOT setting
;; `package-enable-at-startup' to nil.  External packages say `:ensure t'.
(setq package-archives
      '(("gnu"    . "https://mirrors.nju.edu.cn/elpa/gnu/")
        ("nongnu" . "https://mirrors.nju.edu.cn/elpa/nongnu/")
        ("melpa"  . "https://mirrors.nju.edu.cn/elpa/melpa/")))

;;;; Basic behaviour

(setq inhibit-startup-screen t
      ring-bell-function #'ignore
      use-dialog-box nil
      use-short-answers t
      help-window-select t
      sentence-end-double-space nil
      scroll-conservatively 101
      tab-always-indent 'complete
      enable-recursive-minibuffers t
      completions-detailed t
      read-process-output-max (* 1024 1024))

(setq-default indent-tabs-mode nil
              fill-column 80)

(prefer-coding-system 'utf-8)
(when (eq system-type 'windows-nt)
  (setq inhibit-compacting-font-caches t))

;; Keep numbered backups and auto-saves, but out of the working tree.
(let ((auto-save-dir (locate-user-emacs-file "auto-save/")))
  (make-directory auto-save-dir t)
  (setq backup-directory-alist `(("." . ,(locate-user-emacs-file "backups/")))
        backup-by-copying t
        version-control t
        kept-new-versions 10
        kept-old-versions 2
        delete-old-versions t
        auto-save-file-name-transforms `((".*" ,auto-save-dir t))))

(setq recentf-max-saved-items 200
      recentf-exclude '("/tmp/" "^/ssh:"))
(recentf-mode 1)
(savehist-mode 1)
(save-place-mode 1)
(global-auto-revert-mode 1)
(column-number-mode 1)
(electric-pair-mode 1)
(fido-vertical-mode 1)
(which-key-mode 1)

;;;; Look: one theme, two fonts

(load-theme 'modus-vivendi t)

(defun my/setup-fonts (&optional frame)
  "Use Hack for code and a system CJK font for Han characters in FRAME."
  (with-selected-frame (or frame (selected-frame))
    (when (display-graphic-p)
      (when (find-font (font-spec :family "Hack"))
        (set-face-attribute 'default nil :family "Hack" :height 140))
      (let ((cjk (catch 'found
                   (dolist (family '("Noto Sans CJK SC" "PingFang SC"
                                     "Microsoft YaHei"))
                     (when (find-font (font-spec :family family))
                       (throw 'found family))))))
        (when cjk
          (set-fontset-font t 'han (font-spec :family cjk)))))))

(if (daemonp)
    (add-hook 'server-after-make-frame-hook #'my/setup-fonts)
  (my/setup-fonts))

;;;; Code and prose

;; Line numbers in code only; prose wraps at word boundaries.
;; Whitespace stays invisible -- `SPC t w' shows it when you want to look.
(add-hook 'prog-mode-hook #'display-line-numbers-mode)
(add-hook 'prog-mode-hook #'hs-minor-mode)
(add-hook 'text-mode-hook #'visual-line-mode)

(defun my/trim-whitespace-on-save ()
  "Delete trailing whitespace on save in this code buffer.
LIP is excluded because whitespace inside its text blocks is data."
  (unless (derived-mode-p 'lip-mode)
    (add-hook 'before-save-hook #'delete-trailing-whitespace nil t)))
(add-hook 'prog-mode-hook #'my/trim-whitespace-on-save)

;;;; Built-in tools: isearch, xref, compile, dired

(setq isearch-lazy-count t
      xref-search-program (if (executable-find "rg") 'ripgrep 'grep)
      compilation-ask-about-save nil
      compilation-scroll-output 'first-error
      dired-dwim-target t
      dired-listing-switches "-alh"
      dired-kill-when-opening-new-dired-buffer t)
(add-hook 'compilation-filter-hook #'ansi-color-compilation-filter)
(add-hook 'dired-mode-hook #'hl-line-mode)

(defun my/project-root ()
  "Root of the current project, or `default-directory'."
  (if-let* ((project (project-current)))
      (project-root project)
    default-directory))

(defun my/buffer-file ()
  "Return the visited file name or signal a user error."
  (or buffer-file-name (user-error "Buffer is not visiting a file")))

(defun my/compile (command &optional directory)
  "Run COMMAND with `compile' in DIRECTORY, by default the project root."
  (let ((default-directory (or directory (my/project-root))))
    (compile command)))

;;;; Formatting

(defvar-local my/formatter nil
  "Function that formats the current buffer, or nil.")

(defun my/format-with (program &rest args)
  "Replace buffer text with the output of PROGRAM ARGS, fed on stdin.
Uses `replace-buffer-contents', so point and markers survive."
  (unless (executable-find program)
    (user-error "%s not found in PATH" program))
  (let ((out (generate-new-buffer " *format*"))
        (err (make-temp-file "format-err")))
    (unwind-protect
        (if (eql 0 (apply #'call-process-region (point-min) (point-max)
                          program nil (list out err) nil args))
            (replace-buffer-contents out 1.0)
          (user-error "%s failed: %s" program
                      (with-temp-buffer
                        (insert-file-contents err)
                        (string-trim (buffer-string)))))
      (kill-buffer out)
      (delete-file err))))

(defun my/format-buffer ()
  "Format with the buffer's formatter, else Eglot, else reindent."
  (interactive)
  (cond (my/formatter (funcall my/formatter))
        ((bound-and-true-p eglot--managed-mode) (eglot-format-buffer))
        (t (indent-region (point-min) (point-max)))))

(define-minor-mode my/format-on-save-mode
  "Run `my/format-buffer' before saving this buffer."
  :lighter " Fmt"
  (if my/format-on-save-mode
      (add-hook 'before-save-hook #'my/format-buffer nil t)
    (remove-hook 'before-save-hook #'my/format-buffer t)))

;;;; Evil, kept as a guest

(use-package evil
  :ensure t
  :init
  (setq evil-want-keybinding nil
        evil-undo-system 'undo-redo
        evil-respect-visual-line-mode t
        evil-cross-lines t
        evil-symbol-word-search t)
  :config
  (evil-mode 1))

(use-package evil-collection
  :ensure t
  :after evil
  :config (evil-collection-init))

(defun my/local-leader (mode-map commands)
  "Make keymap COMMANDS reachable in MODE-MAP as `C-c m' and Evil `SPC m'."
  (keymap-set mode-map "C-c m" commands)
  (with-eval-after-load 'evil
    (evil-define-key* '(normal visual) mode-map (kbd "SPC m") commands)))

;;;; Completion and language servers

(use-package company
  :ensure t
  :hook ((prog-mode LaTeX-mode) . company-mode)
  :custom
  (company-minimum-prefix-length 2)
  (company-idle-delay 0.2)
  (company-tooltip-align-annotations t)
  (company-selection-wrap-around t))

(use-package eglot
  :defer t
  :custom (eglot-autoshutdown t)
  :config
  (add-to-list 'eglot-server-programs
               `((python-mode python-ts-mode)
                 . ,(eglot-alternatives
                     '(("basedpyright-langserver" "--stdio")
                       ("pyright-langserver" "--stdio")
                       "pylsp")))))

(defconst my/eglot-servers
  '(((python-base-mode) "basedpyright-langserver" "pyright-langserver" "pylsp")
    ((go-ts-mode) "gopls")
    ((c-mode c++-mode c-ts-base-mode) "clangd")
    ((rust-mode rust-ts-mode) "rust-analyzer")
    ((lua-mode lua-ts-mode) "lua-language-server")
    ((sh-mode bash-ts-mode) "bash-language-server"))
  "Modes in which Eglot starts, if one of the listed servers is installed.")

(defun my/eglot-maybe ()
  "Start Eglot when this mode has a language server on PATH."
  (pcase-dolist (`(,modes . ,servers) my/eglot-servers)
    (when (and (apply #'derived-mode-p modes)
               (delq nil (mapcar #'executable-find servers)))
      (eglot-ensure))))
(add-hook 'prog-mode-hook #'my/eglot-maybe)

;; Use Tree-sitter modes only where the grammar is actually installed.
;; `treesit-available-p' is nil when Emacs was built without tree-sitter.
(when (treesit-available-p)
  (dolist (remap '((python python-mode python-ts-mode)
                   (c c-mode c-ts-mode)
                   (cpp c++-mode c++-ts-mode)))
    (when (treesit-language-available-p (car remap))
      (add-to-list 'major-mode-remap-alist (cons (nth 1 remap) (nth 2 remap)))))
  (when (treesit-language-available-p 'go)
    (add-to-list 'auto-mode-alist '("\\.go\\'" . go-ts-mode))))

;;;; LIP (lisp/lip-mode.el)

(autoload 'lip-mode "lip-mode" "Major mode for LIP source files." t)
(add-to-list 'auto-mode-alist '("\\.lip\\'" . lip-mode))
(with-eval-after-load 'lip-mode
  (my/local-leader lip-mode-map (define-keymap "t" #'lip-insert-template)))

;;;; Python

(defun my/python-use-project-venv ()
  "Point `python-shell-virtualenv-root' at the project's .venv or venv."
  (let* ((root (my/project-root))
         (venv (catch 'found
                 (dolist (name '(".venv" "venv"))
                   (let ((dir (expand-file-name name root)))
                     (when (file-directory-p dir) (throw 'found dir)))))))
    (when venv
      (setq-local python-shell-virtualenv-root venv))))

(defun my/python-interpreter ()
  "Python executable for this buffer, preferring the project venv."
  (or (when python-shell-virtualenv-root
        (locate-file "python"
                     (list (expand-file-name
                            (if (eq system-type 'windows-nt) "Scripts" "bin")
                            python-shell-virtualenv-root))
                     exec-suffixes))
      (executable-find "python3")
      (executable-find "python")
      "python3"))

(defun my/python-run (&optional args)
  "Run this file with the project's Python.  With prefix arg, ask for ARGS."
  (interactive (list (and current-prefix-arg (read-string "Arguments: "))))
  (my/compile (format "%s -u %s %s"
                      (shell-quote-argument (my/python-interpreter))
                      (shell-quote-argument (my/buffer-file))
                      (or args ""))))

(defun my/python-run-with-args ()
  "Run this file with prompted arguments."
  (interactive)
  (my/python-run (read-string "Arguments: ")))

(defun my/python-send ()
  "Send the region, or the current definition, to the Python shell."
  (interactive)
  (if (use-region-p)
      (python-shell-send-region (region-beginning) (region-end))
    (python-shell-send-defun)))

(defun my/python-pytest (&rest args)
  "Run pytest through the project's Python with shell-quoted ARGS."
  (my/compile (mapconcat #'identity
                         `(,(shell-quote-argument (my/python-interpreter))
                           "-m" "pytest" "-q" ,@args)
                         " ")))

(defun my/python-test-nearest ()
  "Run the test_ function at or above point."
  (interactive)
  (let ((test (save-excursion
                (end-of-line)
                (and (re-search-backward
                      "^[ \t]*\\(?:async[ \t]+\\)?def[ \t]+\\(test_[[:alnum:]_]*\\)"
                      nil t)
                     (match-string-no-properties 1)))))
    (unless test (user-error "No test_ function at or above point"))
    (my/python-pytest (shell-quote-argument (my/buffer-file))
                      "-k" (shell-quote-argument test))))

(defun my/python-test-file ()
  "Run pytest on this file."
  (interactive)
  (my/python-pytest (shell-quote-argument (my/buffer-file))))

(defun my/python-test-project ()
  "Run the whole test suite."
  (interactive)
  (my/python-pytest))

(defun my/python-lint ()
  "Run Ruff on this file."
  (interactive)
  (my/compile (concat "ruff check " (shell-quote-argument (my/buffer-file)))))

(defun my/python-format ()
  "Format this buffer with Ruff."
  (my/format-with "ruff" "format" "--stdin-filename"
                  (or buffer-file-name "stdin.py") "-"))

(defvar-keymap my/python-map
  "r" #'my/python-run
  "a" #'my/python-run-with-args
  "s" #'my/python-send
  "t" #'my/python-test-nearest
  "f" #'my/python-test-file
  "T" #'my/python-test-project
  "i" #'my/python-lint
  "w" #'my/format-on-save-mode
  "p" #'run-python)

(defun my/python-setup ()
  "Per-buffer Python setup."
  (my/python-use-project-venv)
  (setq-local my/formatter #'my/python-format))
(add-hook 'python-base-mode-hook #'my/python-setup)

(with-eval-after-load 'python
  (dolist (map (list python-mode-map python-ts-mode-map))
    (my/local-leader map my/python-map)))

;;;; Go

(defun my/go-run () "Run this package." (interactive)
       (my/compile "go run ." default-directory))
(defun my/go-build () "Build this package." (interactive)
       (my/compile "go build ." default-directory))
(defun my/go-test-package () "Test this package." (interactive)
       (my/compile "go test -v ." default-directory))
(defun my/go-test-all () "Test all packages." (interactive)
       (my/compile "go test ./..."))

(defun my/go-test-nearest ()
  "Run the Test function at or above point."
  (interactive)
  (let ((name (save-excursion
                (end-of-line)
                (and (re-search-backward "^func[ \t]+\\(Test[[:alnum:]_]*\\)" nil t)
                     (match-string-no-properties 1)))))
    (unless name (user-error "No Test function at or above point"))
    (my/compile (concat "go test -v -run "
                        (shell-quote-argument (format "^%s$" name)) " .")
                default-directory)))

(defun my/go-format ()
  "Format this buffer with gofmt."
  (my/format-with "gofmt"))

(defun my/go-organize-imports ()
  "Organize imports through gopls, or goimports without Eglot."
  (interactive)
  (if (bound-and-true-p eglot--managed-mode)
      (call-interactively #'eglot-code-action-organize-imports)
    (my/format-with "goimports")))

(defvar-keymap my/go-map
  "r" #'my/go-run
  "b" #'my/go-build
  "t" #'my/go-test-nearest
  "f" #'my/go-test-package
  "T" #'my/go-test-all
  "i" #'my/go-organize-imports
  "w" #'my/format-on-save-mode)

(defun my/go-setup ()
  "Per-buffer Go setup: tabs, shown four columns wide."
  (setq-local indent-tabs-mode t
              tab-width 4
              go-ts-mode-indent-offset 4
              my/formatter #'my/go-format))
(add-hook 'go-ts-mode-hook #'my/go-setup)
(with-eval-after-load 'go-ts-mode
  (my/local-leader go-ts-mode-map my/go-map))

;;;; LaTeX (AUCTeX)

(use-package tex
  :ensure auctex
  :defer t
  :init
  (add-hook 'LaTeX-mode-hook #'LaTeX-math-mode)
  (add-hook 'LaTeX-mode-hook #'turn-on-reftex)
  (add-hook 'LaTeX-mode-hook #'TeX-source-correlate-mode)
  :config
  (setq TeX-auto-save t
        TeX-parse-self t
        TeX-source-correlate-start-server t)
  (setq-default TeX-engine 'xetex))

(defun my/latexmk (&rest flags)
  "Run latexmk with XeLaTeX and FLAGS on this file."
  (let ((file (my/buffer-file)))
    (my/compile (mapconcat #'identity
                           `("latexmk" "-pdfxe" "-synctex=1" "-file-line-error"
                             "-interaction=nonstopmode" "-halt-on-error" ,@flags
                             ,(shell-quote-argument (file-name-nondirectory file)))
                           " ")
                (file-name-directory file))))

(defun my/latex-build (&optional full)
  "Build with latexmk.  With prefix arg FULL, force a complete rebuild."
  (interactive "P")
  (apply #'my/latexmk (and full '("-gg"))))
(defun my/latex-rebuild () "Force a complete rebuild." (interactive)
       (my/latexmk "-gg"))
(defun my/latex-clean () "Remove auxiliary files, keep the PDF." (interactive)
       (my/latexmk "-c"))

(with-eval-after-load 'latex
  (my/local-leader LaTeX-mode-map
                   (define-keymap
                     "t" #'my/latex-build
                     "e" #'my/latex-rebuild
                     "v" #'TeX-view
                     "c" #'my/latex-clean)))

;;;; Markdown and Org

(use-package markdown-mode
  :ensure t
  :mode (("\\.md\\'" . gfm-mode)
         ("\\.markdown\\'" . markdown-mode))
  :config
  (setq markdown-command "pandoc")
  (my/local-leader markdown-mode-map
                   (define-keymap
                     "p" #'markdown-preview
                     "e" #'markdown-export
                     "l" #'markdown-live-preview-mode)))

(use-package org
  :defer t
  :config
  (setq org-startup-indented t
        org-hide-emphasis-markers t
        org-todo-keywords
        '((sequence "TODO(t)" "DOING(n)" "|" "DONE(d)" "CANCEL(c)"))))

(use-package evil-org
  :ensure t
  :hook (org-mode . evil-org-mode)
  :config
  (require 'evil-org-agenda)
  (evil-org-agenda-set-keys))

;;;; Other packages worth their weight

(use-package magit :ensure t :defer t)
(use-package vundo :ensure t :defer t)

;;;; Small editing helpers

(defun my/move-line-down ()
  "Move the current line down by one, keeping the column."
  (interactive)
  (let ((col (current-column)))
    (unless (save-excursion (forward-line 1) (eobp))
      (forward-line 1)
      (transpose-lines 1)
      (forward-line -1)
      (move-to-column col))))

(defun my/move-line-up ()
  "Move the current line up by one, keeping the column."
  (interactive)
  (let ((col (current-column)))
    (unless (save-excursion (beginning-of-line) (bobp))
      (transpose-lines 1)
      (forward-line -2)
      (move-to-column col))))

(defun my/insert-timestamp ()
  "Insert the current date and time."
  (interactive)
  (insert (format-time-string "%Y-%m-%d %H:%M:%S")))

(defun my/insert-divider ()
  "Insert a divider line, commented in the buffer's own comment syntax."
  (interactive)
  (beginning-of-line)
  (let ((beg (point)))
    (insert (make-string 68 ?-) "\n")
    (comment-region beg (1- (point)))))

(defun my/insert-file-header ()
  "Insert a commented file header at the top of the buffer."
  (interactive)
  (save-excursion
    (goto-char (point-min))
    (let ((beg (point)))
      (insert (make-string 68 ?=) "\n"
              "File: " (if buffer-file-name
                           (file-name-nondirectory buffer-file-name)
                         (buffer-name))
              "\n"
              "Created: " (format-time-string "%Y-%m-%d %H:%M:%S") "\n")
      (comment-region beg (1- (point))))))

;;;; Space leader: a thin layer over Emacs keymaps

(defvar-keymap my/leader-map
  :doc "Space leader.  Mostly plain Emacs commands and whole Emacs keymaps."
  "SPC" #'execute-extended-command
  ":"   #'eval-expression
  "TAB" #'mode-line-other-buffer
  "-"   #'dired-jump
  "u"   #'vundo
  ;; Whole Emacs keymaps, unchanged: SPC h = C-h, SPC x = C-x, SPC p = C-x p.
  "h"   help-map
  "x"   ctl-x-map
  "p"   project-prefix-map
  "f f" #'find-file
  "f r" #'recentf-open
  "f s" #'save-buffer
  "f R" #'rename-visited-file
  "b b" #'switch-to-buffer
  "b i" #'ibuffer
  "b d" #'kill-current-buffer
  "b r" #'revert-buffer-quick
  "s s" #'imenu
  "s l" #'occur
  "s g" #'project-find-regexp
  "s r" #'rgrep
  "g s" #'magit-status
  "g b" #'magit-blame-addition
  "g l" #'magit-log-buffer-file
  "c a" #'eglot-code-actions
  "c r" #'eglot-rename
  "c f" #'my/format-buffer
  "c e" #'flymake-show-buffer-diagnostics
  "c c" #'compile
  "c g" #'recompile
  "c k" #'kill-compilation
  "t t" #'modus-themes-toggle
  "t w" #'whitespace-mode
  "t l" #'display-line-numbers-mode
  "t v" #'visual-line-mode
  "t f" #'display-fill-column-indicator-mode
  "t s" #'flyspell-mode
  "i d" #'my/insert-timestamp
  "i -" #'my/insert-divider
  "i h" #'my/insert-file-header)

(with-eval-after-load 'evil
  (keymap-set my/leader-map "w" evil-window-map) ; SPC w = C-w
  (evil-define-key '(normal visual motion) 'global (kbd "SPC") my/leader-map)
  (evil-define-key 'normal 'global
    (kbd "K")   #'eldoc-doc-buffer
    (kbd "gr")  #'xref-find-references
    (kbd "[d")  #'flymake-goto-prev-error
    (kbd "]d")  #'flymake-goto-next-error
    (kbd "M-j") #'my/move-line-down
    (kbd "M-k") #'my/move-line-up))

(with-eval-after-load 'which-key
  (which-key-add-keymap-based-replacements my/leader-map
    "f" "file" "b" "buffer" "s" "search" "g" "git" "c" "code"
    "t" "toggle" "i" "insert" "h" "help" "x" "C-x" "p" "project"
    "w" "window"))

;;;; Fcitx5: leave Insert state in English, come back as you left

(defvar-local my/fcitx5-was-active nil
  "Non-nil if Fcitx5 was active when this buffer last left Insert state.")

(defun my/fcitx5 (&rest args)
  "Call fcitx5-remote with ARGS and return its trimmed output."
  (with-temp-buffer
    (ignore-errors (apply #'call-process "fcitx5-remote" nil t nil args))
    (string-trim (buffer-string))))

(defun my/fcitx5-leave-insert ()
  "Remember the input method state, then switch it off."
  (setq my/fcitx5-was-active (equal (my/fcitx5) "2"))
  (when my/fcitx5-was-active (my/fcitx5 "-c")))

(defun my/fcitx5-enter-insert ()
  "Restore the input method if it was on when Insert state was left."
  (when my/fcitx5-was-active (my/fcitx5 "-o")))

(defun my/fcitx5-toggle ()
  "Toggle Fcitx5."
  (interactive)
  (my/fcitx5 "-t"))

(when (and (eq system-type 'gnu/linux) (executable-find "fcitx5-remote"))
  (add-hook 'evil-insert-state-exit-hook #'my/fcitx5-leave-insert)
  (add-hook 'evil-insert-state-entry-hook #'my/fcitx5-enter-insert)
  ;; Needed only if Fcitx5 does not receive C-SPC itself.  If it does,
  ;; delete this line and C-SPC is `set-mark-command' again.
  (keymap-global-set "C-SPC" #'my/fcitx5-toggle))

;;;; Customize and personal additions, loaded last so they win

(load custom-file 'noerror 'nomessage)

(let ((org (locate-user-emacs-file "personal.org"))
      (el (locate-user-emacs-file "personal.el")))
  (cond ((and (file-exists-p el) (file-newer-than-file-p el org))
         (load el nil 'nomessage))
        ((file-exists-p org)
         (require 'org)
         (org-babel-load-file org))))
;;; init.el ends here

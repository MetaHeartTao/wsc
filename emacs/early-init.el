;;; early-init.el --- Emacs 30+ -*- lexical-binding: t; -*-

;; 启动期间暂停 GC，启动完成后恢复
(setq gc-cons-threshold most-positive-fixnum
      gc-cons-percentage 0.6)

(add-hook 'emacs-startup-hook
          (lambda ()
            (setq gc-cons-threshold (* 64 1024 1024)
                  gc-cons-percentage 0.1)))

;; 由 init.el 自己管理包的初始化 -- 不行，这样设置的话就不能load evil
;; (setq package-enable-at-startup nil)

;; 在第一个窗口画出来之前就去掉界面元素，避免闪烁
(setq default-frame-alist
      '((menu-bar-lines . 0)
        (tool-bar-lines . 0)
        (vertical-scroll-bars)))

(setq frame-inhibit-implied-resize t
      inhibit-startup-screen t)

;; native-comp 的警告只记日志，不弹窗口
(setq native-comp-async-report-warnings-errors 'silent)

;;; early-init.el ends here

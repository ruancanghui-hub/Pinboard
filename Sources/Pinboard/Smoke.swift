import AppKit

extension AppHost {
    /// Run from the packaged app so WindowServer and Vision exercise the same
    /// path as a normal launch. Use only throwaway documents and generated text.
    func runSmoke() {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("Pinboard-selfcheck.log")
        func report(_ message: String) {
            let old = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            try? (old + message + "\n").write(to: log, atomically: true, encoding: .utf8)
            print(message)
        }
        try? "".write(to: log, atomically: true, encoding: .utf8)
        report("Start \(store.root.path)")
        guard let c = make(value: NSAttributedString(string: "周四下午\n☐ 整理会议记录\n☑ 试用贴屏\n12 × 8 = 96")),
            let p = windows[c.id]
        else {
            report("FAIL card creation")
            NSApp.terminate(nil)
            return
        }
        p.surface.editor.format(.bold)
        p.commitEdits()
        report(
            "Text \(p.surface.editor.textView.string == c.plain), window \(p.isVisible), status \(status?.button != nil)"
        )
        for edge in DockSide.allCases {
            p.dock(edge)
            p.motion.stop()
            p.setFrame(p.restingTab, display: true)
            report("Dock \(edge.rawValue) \(p.frame) \(p.contentView === p.dockHandle)")
            p.undock()
            p.motion.stop()
            p.setFrame(c.frame, display: true)
        }
        c.locked = true
        p.applyLock()
        report("Lock \(p.ignoresMouseEvents)")
        unlock(c)
        hide(c)
        present(c)
        report("Restore \(!windows[c.id]!.ignoresMouseEvents && windows[c.id]!.isVisible)")
        let source = NSImage(size: .init(width: 380, height: 256), flipped: false) { rect in
            NSColor.systemIndigo.setFill()
            rect.fill()
            NSColor.systemYellow.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 77, dy: 20)).fill()
            return true
        }
        if let pic = make(image: source, asText: false, runOCR: false), let img = windows[pic.id] {
            img.flip()
            img.flip()
            report("Image \(store.image(pic) != nil && !pic.isText && store.thumbnail(pic) != nil)")
        }
        recents.show(entries())
        report("History \(recents.isVisible) count \(entries().count)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.recents.hide()
            self.windows.values.forEach { $0.orderOut(nil) }
            self.welcome.show(self.prefs)
            RecognitionSmoke.smoke { ok, detail in
                report("OCR \(ok): \(detail)")
                #if DEBUG
                    if Bundle.main.object(forInfoDictionaryKey: "PinboardInteractiveCheck") as? Bool == true {
                        report("Interactive mode")
                        self.prefs.startShortcuts()
                        report(
                            "Active: "
                                + PinShortcut.allCases.map { self.prefs.shortcutLabel($0) }.joined(separator: ", ")
                        )
                        report("Conflicts: " + self.prefs.conflicts.map(\.rawValue).joined(separator: ","))
                        return
                    }
                #endif
                self.welcome.hide()
                self.windows.values.forEach { $0.commitEdits() }
                try? FileManager.default.removeItem(at: self.store.root)
                report("Finished")
                NSApp.terminate(nil)
            }
        }
    }
}

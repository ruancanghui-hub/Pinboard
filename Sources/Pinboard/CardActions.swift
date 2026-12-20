import AppKit
import UniformTypeIdentifiers

extension AppHost {
    func paste() {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            as? [URL], !urls.isEmpty
        {
            urls.forEach(importFile)
        } else if let image = NSImage(pasteboard: pasteboard) {
            make(image: image, asText: false)
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            make(value: NSAttributedString(string: text))
        } else {
            alert("剪贴板中没有图片或文字", "请复制一张图片、一段文字或文件，再从剪贴板新建。")
        }
    }
    func importFile(_ url: URL) {
        do {
            guard url.isFileURL else { throw CardError.unreadable }
            let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
            if type?.conforms(to: .image) == true, let img = NSImage(contentsOf: url), img.isValid {
                make(image: img, asText: false)
            } else if type?.conforms(to: .rtf) == true {
                let text = try NSAttributedString(
                    url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                    documentAttributes: nil)
                make(value: text)
            } else if type?.conforms(to: .plainText) == true || url.pathExtension == "md" {
                let text = try String(contentsOf: url)
                make(value: NSAttributedString(string: text))
            } else {
                throw CardError.unreadable
            }
        } catch { alert("无法导入 \(url.lastPathComponent)", error.localizedDescription) }
    }
    func chooseFile() {
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = [.image, .plainText, .rtf]
        dialog.allowsMultipleSelection = true
        dialog.canChooseDirectories = false
        dialog.prompt = "新建卡片"
        dialog.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        if dialog.runModal() == .OK { dialog.urls.forEach(importFile) }
    }
    func copyCard(_ c: PinCard, original: Bool = false) {
        windows[c.id]?.commitEdits()
        let pb = NSPasteboard.general
        if c.isText || original {
            let text = original ? c.originalOCR ?? "" : c.plain
            if text.isEmpty {
                windows[c.id]?.surface.notify("没有可复制的文字")
                return
            }
            pb.clearContents()
            pb.setString(text, forType: .string)
            if !original, let data = c.rich { pb.setData(data, forType: .rtf) }
        } else if let img = store.image(c) {
            pb.clearContents()
            pb.writeObjects([img])
        } else {
            alert("无法复制", CardError.missingImage.localizedDescription)
            return
        }
        windows[c.id]?.surface.notify("已复制")
    }
    func export(_ c: PinCard, rtf: Bool = false) {
        windows[c.id]?.commitEdits()
        let save = NSSavePanel()
        save.level = .modalPanel
        let ext = c.isText ? (rtf ? "rtf" : "txt") : "png"
        save.allowedContentTypes = [c.isText ? (rtf ? .rtf : .plainText) : .png]
        save.nameFieldStringValue = "Pinboard_\(c.id.uuidString.prefix(8)).\(ext)"
        save.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            if rtf && c.rich == nil { c.setText(c.attributed) }
            try store.write(c, to: url, rtf: rtf)
        } catch { alert("导出失败", error.localizedDescription) }
    }

    func tick() {
        let now = Date()
        if !capture.isActive {
            for c in store.cards.values where c.reminder.map({ $0 <= now }) == true {
                c.reminder = nil
                c.modified = now
                present(c)
                windows[c.id]?.surface.notify("提醒时间到了", seconds: 5)
                NSSound(named: "Glass")?.play()
            }
        }
        if now.timeIntervalSince(lastCleanup) > 3600 {
            lastCleanup = now
            for c in store.sorted
            where c.expired(days: prefs.retentionDays, now: now)
                && !reading.contains(c.id) && !syncing.contains(c.id)
            {
                try? store.discard(c)
            }
            updateHistory()
        }
        guard now.timeIntervalSince(lastSync) >= 15 else { return }
        lastSync = now
        for c in store.cards.values where c.notesLink != nil && c.syncError == nil { sync(c, requested: false) }
    }
    func sync(_ c: PinCard, requested: Bool) {
        guard !syncing.contains(c.id), !reading.contains(c.id) else {
            if requested { windows[c.id]?.surface.notify("正在处理，请稍后再试") }
            return
        }
        windows[c.id]?.commitEdits()
        if c.notesLink == nil {
            guard
                requested
                    && confirm(
                        "与 Apple 备忘录同步？", "此卡片的文字和原截图将保存到默认备忘录账户（可能是 iCloud）。之后自动双向同步文字，可随时停止。", yes: "开启同步")
            else { return }
        }
        syncing.insert(c.id)
        let value = c.attributed
        let atStart = c.modified
        notes.sync(link: c.notesLink, title: c.title, text: value, imageURL: c.hasImage ? store.url(c) : nil) {
            [weak self] result in
            guard let self else { return }
            self.syncing.remove(c.id)
            guard self.store.cards[c.id] === c else { return }
            let p = self.windows[c.id]
            p?.commitEdits()
            switch result {
            case .failure(let error):
                c.syncError = error.localizedDescription
                self.changed(c)
                if requested {
                    self.alert("备忘录同步暂停", error.localizedDescription)
                } else {
                    p?.surface.notify("同步暂停，点「…」查看原因", seconds: 4)
                }
            case .success(let output):
                c.syncError = nil
                if let imported = output.importedText {
                    if output.conflict || atStart != c.modified
                        || p?.surface.editor.textView.hasMarkedText() == true
                    {
                        let clone = self.make(
                            image: self.store.image(c), value: imported,
                            at: c.frame.centerPoint.applying(.init(translationX: 28, y: -28)), runOCR: false)
                        if let clone {
                            clone.notesLink = output.link
                            self.changed(clone)
                            c.notesLink = nil
                            self.changed(c)
                            self.alert("两边都有修改，已保留两个版本", "原卡片已停止同步。新卡片显示备忘录中的版本，并继续同步。")
                        } else {
                            c.syncError = "同步存在冲突，请重试。"
                            self.changed(c)
                        }
                        return
                    }
                    c.setText(imported)
                    p?.surface.refresh(reload: true)
                    p?.surface.notify("已从备忘录更新")
                }
                if c.notesLink != output.link || output.importedText != nil || requested {
                    c.notesLink = output.link
                    self.changed(c)
                }
                if let warning = output.warning {
                    self.alert("请检查备忘录附件", warning)
                } else if requested {
                    p?.surface.notify("已与备忘录同步")
                }
            }
        }
    }
}

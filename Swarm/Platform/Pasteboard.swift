import Foundation
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The general pasteboard, for text and images.
enum Pasteboard {
    static var string: String? {
        get {
            #if os(iOS)
            UIPasteboard.general.string
            #else
            NSPasteboard.general.string(forType: .string)
            #endif
        }
        set {
            #if os(iOS)
            UIPasteboard.general.string = newValue
            #else
            NSPasteboard.general.clearContents()
            if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
            #endif
        }
    }

    /// Puts both semantic HTML (`public.html`) and plain text (`public.utf8-plain-text`) on the
    /// pasteboard so formatted apps (Slack, Docs, Notes, Mail) paste rich text while plain-text
    /// targets (terminals, code editors, Shift-Cmd-V) paste clean text.
    static func setRichText(html: String, plainText: String) {
        #if os(iOS)
        UIPasteboard.general.setItems([[
            UTType.html.identifier: Data(html.utf8),
            UTType.utf8PlainText.identifier: plainText,
        ]])
        #else
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(html, forType: .html)
        item.setString(plainText, forType: .string)
        pb.writeObjects([item])
        #endif
    }

    /// Converts Markdown to rich text (`public.html`) alongside its plain-text rendering.
    static func setMarkdownRichText(_ markdown: String) {
        setRichText(html: RichTextCopy.htmlDocument(from: markdown), plainText: MessageCopy.plainText(markdown))
    }

    /// Puts image bytes on the pasteboard with their type.
    static func setImage(_ data: Data, ext: String) {
        let type = UTType(filenameExtension: ext) ?? .png
        #if os(iOS)
        UIPasteboard.general.setData(data, forPasteboardType: type.identifier)
        #else
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: NSPasteboard.PasteboardType(type.identifier))
        if let image = NSImage(data: data) { pb.writeObjects([image]) }
        #endif
    }

    static func setImage(_ image: PlatformImage) {
        #if os(iOS)
        UIPasteboard.general.image = image
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        #endif
    }

    static var hasStrings: Bool {
        #if os(iOS)
        UIPasteboard.general.hasStrings
        #else
        NSPasteboard.general.availableType(from: [.string]) != nil
        #endif
    }

    /// Whether to paste the image rather than the text, when the text is only a path or link,
    /// as screenshot tools put both on the pasteboard.
    static var prefersImage: Bool {
        guard hasImages else { return false }
        guard hasStrings, let s = string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return true }
        let oneLine = !s.contains("\n")
        return oneLine && (s.hasPrefix("/") || s.hasPrefix("~") || s.hasPrefix("file:") || s.hasPrefix("http"))
    }

    static var hasImages: Bool {
        #if os(iOS)
        UIPasteboard.general.hasImages
        #else
        NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
        #endif
    }

    /// The pasteboard image as file bytes and an extension, keeping PNG, JPEG or HEIC as is;
    /// a Mac TIFF becomes PNG.
    static func image() -> (data: Data, ext: String)? {
        guard hasImages else { return nil }
        #if os(iOS)
        let pb = UIPasteboard.general
        for (type, ext) in [(UTType.png, "png"), (.jpeg, "jpg"), (.heic, "heic")] {
            if let data = pb.data(forPasteboardType: type.identifier) { return (data, ext) }
        }
        if let data = pb.image?.pngData() { return (data, "png") }
        return nil
        #else
        return image(in: NSPasteboard.general)
        #endif
    }

    #if os(macOS)
    /// The image on a pasteboard, such as a drag's, as file bytes and an extension.
    static func image(in pb: NSPasteboard) -> (data: Data, ext: String)? {
        for (type, ext) in [(UTType.png, "png"), (.jpeg, "jpg"), (.heic, "heic")] {
            if let data = pb.data(forType: NSPasteboard.PasteboardType(type.identifier)) { return (data, ext) }
        }
        if let image = NSImage(pasteboard: pb), let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff), let data = rep.representation(using: .png, properties: [:]) {
            return (data, "png")
        }
        return nil
    }
    #endif
}

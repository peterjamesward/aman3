import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension ProductView {
    func pasteFromClipboard() {
        let pasteboard = NSPasteboard.general
        if let image = pasteboard.readObjects(
            forClasses: [NSImage.self],
            options: nil
        )?.first as? NSImage {
            guard let card = pastedImageCard(from: image) else {
                model.reportError("The clipboard image could not be read.")
                return
            }
            model.addCards([card])
            model.clearError()
            return
        }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.addCards([.pasted(text: text)])
            model.clearError()
            return
        }
        model.reportError("The clipboard does not contain plain text or an image.")
    }

    static let productDropTypes = [
        UTType.json.identifier,
        UTType.plainText.identifier,
        UTType.image.identifier
    ]

    func handleDrop(_ providers: [NSItemProvider], to sectionID: UUID? = nil) -> Bool {
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            do {
                var cards: [(card: ContentCard, source: ProductContentCard.Source?)] = []
                var existingCardIDs: [UUID] = []
                for provider in providers {
                    if let id = try await productCardID(from: provider) {
                        existingCardIDs.append(id)
                    } else if let sourceCard = try await productSourceCard(from: provider) {
                        cards.append((sourceCard.card, sourceCard.source))
                    } else if let card = try await contentCard(from: provider) {
                        let source: ProductContentCard.Source?
                        if card.origin == .researchNote {
                            source = .researchNotes
                        } else if sourceContentCards.contains(where: {
                            $0.deduplicationHash == card.deduplicationHash
                        }) {
                            source = .contentCards
                        } else {
                            source = nil
                        }
                        cards.append((card, source))
                    }
                }
                guard !cards.isEmpty || !existingCardIDs.isEmpty else {
                    model.reportError("Drop plain text, an image, or a content card.")
                    return
                }
                for id in existingCardIDs {
                    if let sectionID {
                        model.moveCard(id: id, toSectionID: sectionID)
                    } else {
                        model.moveCardToLastSection(id: id)
                    }
                }
                for sourceCard in cards {
                    model.addCards([sourceCard.card], source: sourceCard.source, to: sectionID)
                    if sourceCard.source == .contentCards,
                       model.contentCards.contains(where: { $0.card.id == sourceCard.card.id }) {
                        consumeContentCard(sourceCard.card)
                    }
                }
                model.clearError()
            } catch {
                model.reportError("Could not read dropped content: \(error.localizedDescription)")
            }
        }
        return true
    }

    func productCardID(from provider: NSItemProvider) async throws -> UUID? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
              let data = try await droppedData(from: provider, type: .plainText),
              let value = String(data: data, encoding: .utf8),
              let id = ProductCardDragPayload.cardID(from: value),
              model.contentCards.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    func productSourceCard(from provider: NSItemProvider) async throws -> ProductSourceDragItem? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.json.identifier),
              let data = try await droppedData(from: provider, type: .json) else {
            return nil
        }
        return try? JSONDecoder().decode(ProductSourceDragItem.self, from: data)
    }

    func contentCard(from provider: NSItemProvider) async throws -> ContentCard? {
        if provider.hasItemConformingToTypeIdentifier(UTType.json.identifier),
           let data = try await droppedData(from: provider, type: .json),
           let card = try? JSONDecoder().decode(ContentCard.self, from: data) {
            return card
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            guard let data = try await droppedData(from: provider, type: .image),
                  let image = NSImage(data: data),
                  let card = pastedImageCard(from: image) else {
                throw ProductDropError.unreadableImage
            }
            return card
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            guard let data = try await droppedData(from: provider, type: .plainText),
                  let text = String(data: data, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProductDropError.unreadableText
            }
            return .pasted(text: text)
        }

        return nil
    }

    func returnToSourceList(_ values: [String], source: ProductContentCard.Source) -> Bool {
        var didReturnCard = false
        for value in values {
            guard let id = ProductCardDragPayload.cardID(from: value),
                  model.productCard(id: id)?.source == source,
                  let returnedCard = model.removeCard(id: id) else {
                continue
            }
            if source == .contentCards,
               !model.contentCards.contains(where: { $0.card.id == returnedCard.card.id }) {
                returnContentCard(returnedCard.card)
            }
            didReturnCard = true
        }
        return didReturnCard
    }

    func removeProductCard(id: UUID) {
        guard let removedCard = model.removeCard(id: id) else { return }
        if removedCard.source == .contentCards,
           !model.contentCards.contains(where: { $0.card.id == removedCard.card.id }) {
            returnContentCard(removedCard.card)
        }
    }

    func droppedData(from provider: NSItemProvider, type: UTType) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: data)
                }
            }
        }
    }

    func pastedImageCard(from image: NSImage) -> ContentCard? {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        return .pasted(imagePNGData: pngData)
    }
}

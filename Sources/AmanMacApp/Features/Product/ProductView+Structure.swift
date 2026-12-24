import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension ProductView {
    var productToolbar: some View {
        HStack(spacing: 12) {
            TextField("Product name", text: $model.productName)
                .textFieldStyle(.roundedBorder)
                .font(.title2.weight(.semibold))
                .frame(minWidth: 100, idealWidth: 240, maxWidth: 300)
                .accessibilityLabel("Product name")
                .help("Edit product name")

            Spacer(minLength: 12)

            Button("New") {
                request(.newProduct)
            }
            .help("Create a new product")

            Button("Open…") {
                model.refreshProducts()
                isOpenSheetPresented = true
            }
            .help("Open a saved product")

            Button("Save") {
                model.saveProduct()
            }
            .disabled(model.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .keyboardShortcut("s", modifiers: .command)
            .help("Save product")

            Button("Export MyST…", action: exportMySTProject)
                .disabled(model.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Export this Product as a MyST book project")

            Button {
                toggleCompactLayout()
            } label: {
                Image(systemName: compactLayout ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
            }
            .buttonStyle(.plain)
            .help(compactLayout ? "Use comfortable spacing" : "Use compact spacing")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    var structurePane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Product Structure")
                    .font(.headline)
                Spacer()
                Button(action: pasteFromClipboard) {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .help("Paste clipboard text or an image into the product")
                Text(model.contentCards.count.formatted())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)

            Divider()

            if !model.usesSections {
                ProductHierarchyPrompt(
                    title: "Use sections",
                    compactLayout: compactLayout,
                    action: model.useSections
                )
                .padding(.horizontal, compactLayout ? 8 : 14)
            } else if !model.usesChapters {
                ProductHierarchyPrompt(
                    title: "Use chapters",
                    compactLayout: compactLayout,
                    action: model.useChapters
                )
                .padding(.horizontal, compactLayout ? 8 : 14)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: compactLayout ? 5 : 12) {
                    ForEach(model.chapters) { chapter in
                        chapterView(chapter)
                    }

                    if model.contentCards.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "rectangle.stack.badge.plus")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("Drop content cards here")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140)
                        .contentShape(Rectangle())
                    }
                }
                .padding(compactLayout ? 8 : 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onDrop(
                of: Self.productDropTypes,
                isTargeted: nil
            ) { providers in
                handleDrop(providers)
            }
        }
    }

    @ViewBuilder
    func chapterView(_ chapter: ProductChapter) -> some View {
        if model.usesChapters {
            HStack(alignment: .top, spacing: 6) {
                ProductHierarchyHeader(
                    level: .chapter,
                    title: chapterTitleBinding(chapter.id),
                    abstract: chapterAbstractBinding(chapter.id),
                    compactLayout: compactLayout,
                    isCollapsed: collapsedChapterIDs.contains(chapter.id),
                    isSuggestingAbstract: model.isSuggestingAbstract(chapter.id),
                    abstractSuggestionError: model.abstractSuggestionError(chapter.id),
                    suggestAbstract: {
                        await model.suggestChapterAbstract(
                            chapter.id,
                            useFoundationModels: useFoundationModels,
                            baseURL: ollamaURL,
                            model: selectedModel,
                            contextTokenLimit: contextTokenLimit,
                            outputTokenLimit: outputTokenLimit
                        )
                    },
                    toggleCollapse: {
                        toggleChapter(chapter.id)
                    }
                )
                Button {
                    model.addChapter(after: chapter.id)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Add a chapter after this one")
                .accessibilityLabel("Add chapter")
                if chapter.contentCards.isEmpty, model.chapters.count > 1 {
                    Button {
                        model.removeEmptyChapter(chapter.id)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove empty chapter")
                    .accessibilityLabel("Remove empty chapter")
                }
            }
        }

        if !collapsedChapterIDs.contains(chapter.id) {
            ForEach(chapter.sections) { section in
                sectionView(section, in: chapter)
            }
        }
    }

    @ViewBuilder
    func sectionView(_ section: ProductSection, in chapter: ProductChapter) -> some View {
        VStack(alignment: .leading, spacing: compactLayout ? 3 : 7) {
            if model.usesSections {
                HStack(alignment: .top, spacing: 6) {
                    ProductHierarchyHeader(
                        level: .section,
                        title: sectionTitleBinding(section.id),
                        abstract: sectionAbstractBinding(section.id),
                        compactLayout: compactLayout,
                        isCollapsed: collapsedSectionIDs.contains(section.id),
                        isSuggestingAbstract: model.isSuggestingAbstract(section.id),
                        abstractSuggestionError: model.abstractSuggestionError(section.id),
                        suggestAbstract: {
                            await model.suggestSectionAbstract(
                                section.id,
                                useFoundationModels: useFoundationModels,
                                baseURL: ollamaURL,
                                model: selectedModel,
                                contextTokenLimit: contextTokenLimit,
                                outputTokenLimit: outputTokenLimit
                            )
                        },
                        toggleCollapse: {
                            toggleSection(section.id)
                        }
                    )
                    Button {
                        model.addSection(after: section.id)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Add a section after this one")
                    .accessibilityLabel("Add section")
                    if section.contentCards.isEmpty, chapter.sections.count > 1 {
                        Button {
                            model.removeEmptySection(section.id)
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove empty section")
                        .accessibilityLabel("Remove empty section")
                    }
                }
            }

            if !collapsedSectionIDs.contains(section.id) {
                ForEach(section.contentCards) { productCard in
                    let index = model.flatIndex(of: productCard.id)
                    ProductCardRow(
                        productCard: productCard,
                        index: index,
                        count: model.contentCards.count,
                        compactLayout: compactLayout,
                        moveDestinations: moveDestinations(from: section.id),
                        renderingHint: productCard.renderingHint,
                        updateRenderingHint: {
                            model.updateRenderingHint($0, for: productCard.id)
                        },
                        duplicate: {
                            model.duplicateCard(id: productCard.id)
                        },
                        move: { model.moveCard(id: productCard.id, by: $0) },
                        moveToSection: {
                            model.moveCard(id: productCard.id, toSectionID: $0)
                        },
                        dropCard: {
                            model.moveCard(
                                id: $0,
                                relativeTo: productCard.id,
                                after: $1
                            )
                        },
                        remove: { removeProductCard(id: productCard.id) }
                    )

                    if model.usesSections,
                       section.contentCards.last?.id != productCard.id {
                        ProductCardSplitMenu(
                            compactLayout: compactLayout,
                            offersChapter: model.usesChapters,
                            splitSection: { model.splitSection(after: productCard.id) },
                            splitChapter: { model.splitChapter(after: productCard.id) }
                        )
                    }
                }
            }

            if model.usesChapters,
               let sectionIndex = chapter.sections.firstIndex(where: { $0.id == section.id }),
               sectionIndex + 1 < chapter.sections.count {
                ProductChapterBoundary(
                    compactLayout: compactLayout,
                    action: {
                        model.splitChapter(
                            beforeSectionID: chapter.sections[sectionIndex + 1].id
                        )
                    }
                )
            }
        }
        .onDrop(
            of: Self.productDropTypes,
            isTargeted: nil
        ) { providers in
            handleDrop(providers, to: section.id)
        }
    }

    var rightPane: some View {
        VStack(spacing: 0) {
            Picker("Product pane", selection: $selectedRightPane) {
                ForEach(RightPane.allCases) { pane in
                    Label(pane.title, systemImage: pane.symbolName)
                        .labelStyle(.iconOnly)
                        .help(pane.title)
                        .tag(pane)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Product pane")
            .padding(.horizontal, 14)
            .padding(.vertical, compactLayout ? 6 : 10)
            Divider()

            switch selectedRightPane {
            case .preview:
                previewPane
            case .researchNotes:
                researchNotesPane
            case .contentCards:
                contentCardsPane
            }
        }
    }

    var openProductSheet: some View {
        NavigationStack {
            Group {
                if model.products.isEmpty {
                    Text("No saved products yet.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(model.products) { product in
                        Button {
                            isOpenSheetPresented = false
                            request(.openProduct(product.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(product.name)
                                    .font(.headline)
                                Text("\(product.contentCards.count.formatted()) content cards")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .appListRow()
                        }
                        .buttonStyle(.plain)
                    }
                    .appListSurface()
                }
            }
            .navigationTitle("Open Product")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        isOpenSheetPresented = false
                    }
                }
            }
        }
        .frame(minWidth: 420, minHeight: 320)
    }
}

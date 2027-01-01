import API
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct UploadView: View {
  @Environment(\.dismiss) var dismiss

  // StateObject keeps the same model when the presenting view re-renders (for example after returning
  // from the background); otherwise a fresh model would be created that never loads.
  @StateObject var model: Model
  @State private var importMode: ImportMode = .files
  @State private var isImporterPresented = false

  enum ImportMode {
    case files, folder
  }

  var body: some View {
    NavigationStack {
      Form {
        if model.isLoading {
          Section {
            ProgressView("Loading library…")
              .frame(maxWidth: .infinity)
          }
        } else if let loadError = model.loadError {
          Section {
            Text(loadError)
              .foregroundStyle(.red)
            Button("Retry") { model.onAppear() }
          }
        } else {
          destinationSection
          filesSection
          ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
            UploadItemSection(
              item: item,
              index: index + 1,
              mediaType: model.mediaType,
              isLocked: model.isUploading,
              onMatch: { model.onBeginMatch(item) },
              onRemove: { model.onRemoveItem(item) }
            )
          }
          if model.isFinished {
            summarySection
          }
        }
      }
      .navigationTitle("Upload")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { toolbar }
      .fileImporter(
        isPresented: $isImporterPresented,
        allowedContentTypes: importMode == .folder ? [.folder] : [.item],
        allowsMultipleSelection: true
      ) { result in
        switch result {
        case .success(let urls):
          model.onFilesPicked(urls)
        case .failure(let error):
          model.pickerError = error.localizedDescription
        }
      }
      .sheet(item: $model.matchingItem) { item in
        MetadataMatchSheet(model: model, item: item)
      }
    }
    .interactiveDismissDisabled(model.isUploading)
    .onAppear { model.onAppear() }
    .onDisappear { model.onDisappear() }
  }

  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    ToolbarItem(placement: .cancellationAction) {
      Button {
        dismiss()
      } label: {
        Label("Close", systemImage: "xmark")
      }
      .tint(.primary)
      .disabled(model.isUploading)
    }

    ToolbarItem(placement: .confirmationAction) {
      if model.isUploading {
        ProgressView()
      } else {
        Button("Upload") { model.onStartUpload() }
          .disabled(!model.canStartUpload)
      }
    }
  }

  private var destinationSection: some View {
    Section("Destination") {
      LabeledContent("Library", value: model.libraryName)

      if model.folders.count > 1 {
        Picker("Folder", selection: $model.selectedFolderID) {
          ForEach(model.folders) { folder in
            Text(folder.fullPath).tag(Optional(folder.id))
          }
        }
        .disabled(model.isUploading)
      } else if let folder = model.folders.first {
        LabeledContent("Folder", value: folder.fullPath)
      }

      if model.mediaType == .book, !model.providers.isEmpty {
        Picker("Metadata Provider", selection: $model.selectedProvider) {
          ForEach(model.providers) { provider in
            Text(provider.text).tag(provider.value)
          }
        }
        .disabled(model.isUploading)
      }
    }
  }

  private var filesSection: some View {
    Section {
      Button {
        importMode = .folder
        isImporterPresented = true
      } label: {
        Label("Choose Folder…", systemImage: "folder")
      }
      .disabled(model.isUploading)

      Button {
        importMode = .files
        isImporterPresented = true
      } label: {
        Label("Choose Files…", systemImage: "doc.badge.plus")
      }
      .disabled(model.isUploading)

      if !model.items.isEmpty {
        Button {
          model.onAutoMatchAll()
        } label: {
          Label("Find Metadata for All", systemImage: "wand.and.stars")
        }
        .disabled(model.isUploading || model.items.contains(where: \.isMatching))
      }

      if let pickerError = model.pickerError {
        Text(pickerError)
          .foregroundStyle(.red)
      }

      if !model.ignoredFiles.isEmpty {
        DisclosureGroup("^[\(model.ignoredFiles.count) file](inflect: true) ignored") {
          ForEach(model.ignoredFiles, id: \.self) { path in
            Text(path)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      }
    } header: {
      Text("Files")
    } footer: {
      Text(
        "Pick a folder named Author/Series/Title (or just Title) to fill in the details automatically. Loose audio files become one book each."
      )
    }
  }

  private var summarySection: some View {
    Section {
      let uploaded = model.items.filter { $0.status == .uploaded }.count
      Label("^[\(uploaded) item](inflect: true) uploaded", systemImage: "checkmark.circle")
      Text("New items appear in the library once the server scans its folders.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }
}

// MARK: - Item

private struct UploadItemSection: View {
  @Bindable var item: UploadView.Item
  let index: Int
  let mediaType: Library.MediaType
  let isLocked: Bool
  let onMatch: () -> Void
  let onRemove: () -> Void

  private var isEditable: Bool {
    !isLocked && item.status != .uploaded
  }

  var body: some View {
    Section {
      TextField("Title", text: $item.title)
        .disabled(!isEditable)
      if mediaType == .book {
        TextField("Author", text: $item.author)
          .disabled(!isEditable)
        HStack {
          TextField("Series", text: $item.series)
          Divider()
          TextField("#", text: $item.sequence)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 60)
            .disabled(item.series.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .disabled(!isEditable)

        if !item.hasValidSequence {
          Text("Use a number like 1 or 2.5 for the series position.")
            .font(.footnote)
            .foregroundStyle(.red)
        }
      }

      Button(action: onMatch) {
        HStack {
          Label("Find Metadata", systemImage: "magnifyingglass")
          Spacer()
          if item.isMatching {
            ProgressView()
          }
        }
      }
      .disabled(!isEditable || item.isMatching)

      if let note = item.matchNote {
        Text(note)
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      DisclosureGroup {
        ForEach(item.files, id: \.self) { file in
          HStack {
            Text(file.filename)
              .lineLimit(1)
              .truncationMode(.middle)
            Spacer()
            Text(file.size, format: .byteCount(style: .file))
              .foregroundStyle(.secondary)
          }
          .font(.caption)
        }
      } label: {
        Text(
          "^[\(item.files.count) file](inflect: true) · \(item.totalSize.formatted(.byteCount(style: .file)))"
        )
      }

      statusRow

      if isEditable {
        Button("Remove", role: .destructive, action: onRemove)
      }
    } header: {
      Text("Item \(index)")
    }
  }

  @ViewBuilder
  private var statusRow: some View {
    switch item.status {
    case .pending:
      EmptyView()
    case .checking:
      Label("Checking…", systemImage: "hourglass")
        .foregroundStyle(.secondary)
    case .uploading(let progress):
      VStack(alignment: .leading) {
        ProgressView(value: progress)
        Text(progress, format: .percent.precision(.fractionLength(0)))
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    case .uploaded:
      Label("Uploaded", systemImage: "checkmark.circle.fill")
        .foregroundStyle(.green)
    case .skipped(let message):
      Label(message, systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
    case .failed(let message):
      Label(message, systemImage: "xmark.octagon.fill")
        .foregroundStyle(.red)
    }
  }
}

// MARK: - Metadata match

private struct MetadataMatchSheet: View {
  @Environment(\.dismiss) var dismiss
  @ObservedObject var model: UploadView.Model
  let item: UploadView.Item

  var body: some View {
    NavigationStack {
      List {
        Section {
          TextField("Title", text: $model.matchTitle)
            .onSubmit { model.onSearchMetadata() }
          if model.mediaType == .book {
            TextField("Author", text: $model.matchAuthor)
              .onSubmit { model.onSearchMetadata() }
          }
          Button {
            model.onSearchMetadata()
          } label: {
            Label("Search", systemImage: "magnifyingglass")
          }
          .disabled(model.isSearching || model.matchTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        } footer: {
          if model.mediaType == .book,
            let provider = model.providers.first(where: { $0.value == model.selectedProvider })
          {
            Text("Searching \(provider.text)")
          }
        }

        Section {
          if model.isSearching {
            ProgressView()
              .frame(maxWidth: .infinity)
          } else if let error = model.searchError {
            Text(error)
              .foregroundStyle(.secondary)
          } else {
            ForEach(model.matchResults) { match in
              Button {
                model.onApplyMatch(match)
                dismiss()
              } label: {
                MatchRow(match: match)
              }
              .tint(.primary)
            }
          }
        }
      }
      .navigationTitle("Find Metadata")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Label("Close", systemImage: "xmark")
          }
          .tint(.primary)
        }
      }
    }
  }
}

private struct MatchRow: View {
  let match: MetadataMatch

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      LazyImage(url: match.coverURL) { state in
        if let image = state.image {
          image.resizable().scaledToFill()
        } else {
          Color.secondary.opacity(0.2)
        }
      }
      .frame(width: 50, height: 75)
      .clipShape(.rect(cornerRadius: 4))

      VStack(alignment: .leading, spacing: 2) {
        Text(match.title ?? String(localized: "Untitled"))
          .font(.headline)
        if let subtitle = match.subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.subheadline)
        }
        if let author = match.author, !author.isEmpty {
          Text(author)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        if let series = match.series, !series.isEmpty {
          Text(match.sequence.map { "\(series) #\($0)" } ?? series)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if let narrator = match.narrator, !narrator.isEmpty {
          Text("Narrated by \(narrator)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if let year = match.publishedYear, !year.isEmpty {
          Text(year)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
    }
    .contentShape(.rect)
  }
}

// MARK: - Model

extension UploadView {
  enum Status: Equatable {
    case pending
    case checking
    case uploading(Double)
    case uploaded
    case skipped(String)
    case failed(String)
  }

  @Observable
  final class Item: Identifiable {
    let id = UUID()
    var title: String
    var author: String
    var series: String
    /// Position in the series; sent to the server through the title folder name.
    var sequence: String
    let files: [UploadFile]
    var status: Status = .pending
    var isMatching = false
    var matchNote: String?

    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Empty, or a number the server can parse (see `UploadGrouping.isValidSequence`).
    var hasValidSequence: Bool {
      let sequence = sequence.trimmingCharacters(in: .whitespaces)
      return sequence.isEmpty || UploadGrouping.isValidSequence(sequence)
    }

    init(title: String, author: String = "", series: String = "", sequence: String = "", files: [UploadFile]) {
      self.title = title
      self.author = author
      self.series = series
      self.sequence = sequence
      self.files = files
    }
  }

  @Observable
  class Model: ObservableObject {
    var isLoading: Bool
    var loadError: String?
    var libraryName: String
    var mediaType: Library.MediaType
    var folders: [UploadDestination.Folder]
    var selectedFolderID: String?
    var providers: [MetadataProvider]
    var selectedProvider: String
    var items: [Item]
    var ignoredFiles: [String]
    var pickerError: String?
    var isUploading: Bool
    var isFinished: Bool

    var matchingItem: Item?
    var matchTitle: String = ""
    var matchAuthor: String = ""
    var matchResults: [MetadataMatch] = []
    var isSearching = false
    var searchError: String?

    var canStartUpload: Bool {
      !isUploading && selectedFolderID != nil
        && items.contains { $0.status != .uploaded }
        && items.allSatisfy { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty && $0.hasValidSequence }
    }

    func onAppear() {}
    func onDisappear() {}
    func onFilesPicked(_ urls: [URL]) {}
    func onRemoveItem(_ item: Item) {}
    func onBeginMatch(_ item: Item) {}
    func onSearchMetadata() {}
    func onApplyMatch(_ match: MetadataMatch) {}
    func onAutoMatchAll() {}
    func onStartUpload() {}

    init(
      isLoading: Bool = false,
      loadError: String? = nil,
      libraryName: String = "",
      mediaType: Library.MediaType = .book,
      folders: [UploadDestination.Folder] = [],
      selectedFolderID: String? = nil,
      providers: [MetadataProvider] = [],
      selectedProvider: String = "google",
      items: [Item] = [],
      ignoredFiles: [String] = [],
      isUploading: Bool = false,
      isFinished: Bool = false
    ) {
      self.isLoading = isLoading
      self.loadError = loadError
      self.libraryName = libraryName
      self.mediaType = mediaType
      self.folders = folders
      self.selectedFolderID = selectedFolderID
      self.providers = providers
      self.selectedProvider = selectedProvider
      self.items = items
      self.ignoredFiles = ignoredFiles
      self.isUploading = isUploading
      self.isFinished = isFinished
    }
  }
}

#Preview("Upload - Empty") {
  UploadView(model: .init(libraryName: "Audiobooks"))
}

#Preview("Upload - Items") {
  UploadView(
    model: .init(
      libraryName: "Audiobooks",
      providers: [MetadataProvider(value: "google", text: "Google Books")],
      items: [
        .init(
          title: "The Hobbit",
          author: "J.R.R. Tolkien",
          files: [UploadFile(url: URL(filePath: "/tmp/01.mp3"), filename: "01.mp3", size: 52_000_000)]
        )
      ]
    )
  )
}

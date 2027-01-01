import API
import Combine
import SwiftUI

/// Edits a book's metadata on the server, porting the web client's "Details", "Cover" and "Match" tabs.
struct BookEditView: View {
  @Environment(\.dismiss) var dismiss

  @StateObject var model: Model

  var body: some View {
    NavigationStack {
      content
        .safeAreaInset(edge: .top, spacing: 0) {
          Picker("Section", selection: $model.selectedTab) {
            ForEach(Tab.allCases, id: \.self) { tab in
              Text(tab.title).tag(tab)
            }
          }
          .pickerStyle(.segmented)
          .padding(.horizontal)
          .padding(.vertical, 8)
          .background(.bar)
        }
        .navigationTitle("Edit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .overlay {
          if model.isBusy {
            ProgressView()
              .controlSize(.large)
              .padding(24)
              .background(.regularMaterial, in: .rect(cornerRadius: 16))
          }
        }
        .alert(
          "Something Went Wrong",
          isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
          )
        ) {
          Button("OK", role: .cancel) {}
        } message: {
          Text(model.errorMessage ?? "")
        }
    }
    .interactiveDismissDisabled(model.hasUnsavedChanges || model.isBusy)
    .onAppear { model.onAppear() }
  }

  @ViewBuilder
  private var content: some View {
    if model.isLoading {
      ProgressView("Loading book details...")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if let loadError = model.loadError {
      ContentUnavailableView {
        Label("Unable to Load Book", systemImage: "exclamationmark.triangle")
      } description: {
        Text(loadError)
      } actions: {
        Button("Try Again") { model.onAppear() }
      }
    } else {
      switch model.selectedTab {
      case .details:
        BookEditDetailsTab(model: model)
      case .cover:
        BookEditCoverTab(model: model)
      case .match:
        BookEditMatchTab(model: model)
      }
    }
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
      .disabled(model.isBusy)
    }

    if model.selectedTab == .details {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") { model.onSaveDetails() }
          .disabled(!model.hasUnsavedChanges || model.isBusy)
      }
    }
  }
}

extension BookEditView {
  enum Tab: CaseIterable {
    case details, cover, match

    var title: LocalizedStringResource {
      switch self {
      case .details: "Details"
      case .cover: "Cover"
      case .match: "Match"
      }
    }
  }

  /// An editable row in a list field (authors, narrators, series, genres, tags).
  struct Entry: Identifiable, Equatable {
    let id = UUID()
    /// Server ID for authors and series that already exist.
    var serverID: String?
    var name: String
    /// Only used by series.
    var sequence: String = ""
  }

  struct DetailsForm: Equatable {
    var title = ""
    var subtitle = ""
    var authors: [Entry] = []
    var narrators: [Entry] = []
    var series: [Entry] = []
    var genres: [Entry] = []
    var tags: [Entry] = []
    var publishedYear = ""
    var publisher = ""
    var description = ""
    var language = ""
    var isbn = ""
    var asin = ""
    var explicit = false
    var abridged = false
  }

  /// An image file that already exists in the book's folder on the server.
  struct LocalImage: Identifiable, Hashable {
    let ino: String
    let filename: String
    let path: String

    var id: String { ino }
  }

  /// Fields of a match result that can be applied, like the checkboxes in the web client.
  enum MatchField: CaseIterable, Hashable {
    case cover, title, subtitle, authors, narrators, series, description, publisher, publishedYear
    case genres, tags, language, isbn, asin, explicit, abridged

    var title: LocalizedStringResource {
      switch self {
      case .cover: "Cover"
      case .title: "Title"
      case .subtitle: "Subtitle"
      case .authors: "Authors"
      case .narrators: "Narrators"
      case .series: "Series"
      case .description: "Description"
      case .publisher: "Publisher"
      case .publishedYear: "Publish Year"
      case .genres: "Genres"
      case .tags: "Tags"
      case .language: "Language"
      case .isbn: "ISBN"
      case .asin: "ASIN"
      case .explicit: "Explicit"
      case .abridged: "Abridged"
      }
    }
  }

  @Observable
  class Model: ObservableObject {
    typealias Entry = BookEditView.Entry
    typealias DetailsForm = BookEditView.DetailsForm
    typealias LocalImage = BookEditView.LocalImage
    typealias MatchField = BookEditView.MatchField

    let bookID: String

    var selectedTab: Tab = .details
    var isLoading = true
    var loadError: String?
    var errorMessage: String?
    var isBusy = false

    // Details
    var form = DetailsForm()
    var originalForm = DetailsForm()
    var hasUnsavedChanges: Bool { form != originalForm }

    // Cover
    var coverURL: URL?
    var localImages: [LocalImage] = []
    var coverProviders: [SearchProvider] = EditProviders.fallback.covers
    var coverProvider = "best"
    var coverSearchTitle = ""
    var coverSearchAuthor = ""
    var coverResults: [URL] = []
    var isSearchingCovers = false
    var coverSearchError: String?

    // Match
    var matchProviders: [SearchProvider] = EditProviders.fallback.books
    var matchProvider = "google"
    var matchTitle = ""
    var matchAuthor = ""
    var matchResults: [BookMatch] = []
    var isSearchingMatches = false
    var matchSearchError: String?

    init(bookID: String) {
      self.bookID = bookID
    }

    func onAppear() {}
    func onSaveDetails() {}

    func onSearchCovers() {}
    func onSelectCover(_ url: URL) {}
    func onSelectLocalImage(_ image: LocalImage) {}
    func onUploadCover(_ data: Data) {}
    func onSetCoverFromURL(_ urlString: String) {}
    func onRemoveCover() {}
    func loadLocalImage(_ image: LocalImage) async -> UIImage? { nil }

    func onSearchMatches() {}
    func onApplyMatch(_ match: BookMatch, fields: Set<MatchField>) {}
  }
}

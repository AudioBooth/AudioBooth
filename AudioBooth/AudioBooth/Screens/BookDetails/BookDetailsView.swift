import API
import Combine
import CoreNFC
import Models
import RichText
import SwiftUI

struct BookDetailsView: View {
  @Environment(\.appTheme) var theme

  @StateObject var model: Model

  @State private var collectionSelector: CollectionMode?
  @State private var selectedTabIndex: Int = 0
  @State private var isDescriptionExpanded: Bool = false
  @State private var isShowingFullScreenCover = false
  @State private var isShowingEditor = false
  @State private var didEditBook = false
  @Namespace private var coverNamespace

  private enum CoordinateSpaces {
    case scrollView
  }

  var body: some View {
    GeometryReader { proxy in
      if proxy.size.width > proxy.size.height, proxy.size.width >= 700 {
        landscapeLayout(
          coverWidth: proxy.leadingPanelWidth ?? proxy.size.width / 2,
          showsActionButtonsUnderCover: proxy.size.height + proxy.safeAreaInsets.bottom >= 500
        )
      } else {
        portraitLayout
      }
    }
    .background(theme.colors.background.page.ignoresSafeArea())
    .fullScreenCover(item: $model.ebookReader) { model in
      EbookReaderContainer(model: model)
    }
    .fullScreenCover(isPresented: $isShowingFullScreenCover) {
      if let coverURL = model.coverURL {
        FullScreenCoverView(coverURL: coverURL)
          .zoomTransition(sourceID: "cover", in: coverNamespace)
      }
    }
    .overlay {
      if model.isLoading {
        ProgressView("Loading book details...")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(theme.colors.background.page.ignoresSafeArea())
      } else if let error = model.error {
        ContentUnavailableView {
          Label("Unable to Load Book", systemImage: "exclamationmark.triangle")
        } description: {
          Text(error)
        } actions: {
          Button("Try Again") {
            model.onAppear()
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.background.page.ignoresSafeArea())
      }
    }
    .toolbar {
      if model.downloadState != .downloaded {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            model.onDownloadTapped()
          } label: {
            switch model.downloadState {
            case .notDownloaded:
              Label("Download", systemImage: "arrow.down.circle")
            case .downloading:
              Label("Cancel", systemImage: "stop.circle")
            case .downloaded:
              EmptyView()
            }
          }
          .tint(.primary)
        }

        if #available(iOS 26.0, *) {
          ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
      }

      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          if model.actions.contains(.addToCollection) {
            Button(action: { collectionSelector = .collections }) {
              Label("Add to Collection", systemImage: "square.stack.3d.up.fill")
            }
          }

          Button(action: { collectionSelector = .playlists }) {
            Label("Add to Playlist", systemImage: "text.badge.plus")
          }

          if model.actions.contains(.viewBookmarks) {
            Button(action: { model.bookmarks?.isPresented = true }) {
              Label("Your Bookmarks", systemImage: "bookmark.fill")
            }
          }

          if Audiobookshelf.shared.authentication.server?.permissions?.download == true {
            Button(action: { model.onDownloadTapped() }) {
              switch model.downloadState {
              case .downloading:
                Label("Cancel", systemImage: "stop.circle")
              case .downloaded:
                Label("Remove Download", systemImage: "trash")
              case .notDownloaded:
                Label("Download", systemImage: "arrow.down.circle")
              }
            }
          }

          if model.actions.contains(.downloadToWatch) {
            Button(action: model.onDownloadToWatchTapped) {
              Label("Download to Apple Watch", systemImage: "applewatch")
            }
          }

          if model.actions.contains(.addToQueue) {
            Button(action: model.onAddToQueueTapped) {
              Label("Add to Queue", systemImage: "text.badge.plus")
            }
          } else if model.actions.contains(.removeFromQueue) {
            Button(action: model.onRemoveFromQueueTapped) {
              Label("Remove from Queue", systemImage: "text.badge.minus")
            }
          }

          if model.actions.contains(.markAsFinished) {
            Button(action: model.onMarkFinishedTapped) {
              Label("Mark as Finished", systemImage: "checkmark.shield")
            }
          }

          if model.actions.contains(.resetProgress) {
            Button(action: model.onResetProgressTapped) {
              Label("Reset Progress", systemImage: "arrow.counterclockwise")
            }
          }

          shareActions

          ereaderDevices

          if model.actions.contains(.writeNFCTag) {
            Divider()

            Button(action: model.onWriteTagTapped) {
              Label("Write NFC tag", systemImage: "sensor.tag.radiowaves.forward")
            }
          }

          if canEditBook {
            Button(action: { isShowingEditor = true }) {
              Label("Edit", systemImage: "pencil")
            }
          }
        } label: {
          Label("More", systemImage: "ellipsis")
        }
        .tint(.primary)
      }
    }
    .sheet(
      isPresented: $isShowingEditor,
      onDismiss: {
        // Reload once when the sheet closes instead of after every edit.
        if didEditBook {
          didEditBook = false
          model.onAppear()
        }
      }
    ) {
      BookEditView(model: BookEditViewModel(bookID: model.bookID) { didEditBook = true })
    }
    .sheet(item: $collectionSelector) { mode in
      CollectionSelectorSheet(
        model: CollectionSelectorSheetModel(bookID: model.bookID, mode: mode)
      )
    }
    .sheet(
      isPresented: Binding(
        get: { model.bookmarks?.isPresented ?? false },
        set: { newValue in model.bookmarks?.isPresented = newValue }
      )
    ) {
      if let bookmarks = model.bookmarks {
        BookmarkViewerSheet(model: bookmarks)
      }
    }
    .onAppear(perform: model.onAppear)
  }

  /// Admins can always edit; other users need the server's "update" permission.
  private var canEditBook: Bool {
    guard let server = Audiobookshelf.shared.authentication.server else { return false }
    return server.permissions?.update == true || server.userType == .admin || server.userType == .root
  }

  private var portraitLayout: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          cover(offset: proxy.safeAreaInsets.top)
            .frame(height: 266 + proxy.safeAreaInsets.top)

          contentSections(showsActionButtons: true)
            .padding()
            .background(theme.colors.background.page.ignoresSafeArea())
        }
        .padding(.vertical)
      }
      .coordinateSpace(name: CoordinateSpaces.scrollView)
      .ignoresSafeArea(edges: .top)
    }
  }

  private func landscapeLayout(coverWidth: CGFloat, showsActionButtonsUnderCover: Bool) -> some View {
    HStack(spacing: 0) {
      simpleCover(width: coverWidth, showsActionButtons: showsActionButtonsUnderCover)

      ScrollView {
        contentSections(showsActionButtons: !showsActionButtonsUnderCover)
          .padding()
      }
      .background(theme.colors.background.page.ignoresSafeArea())
    }
  }

  private func contentSections(showsActionButtons: Bool) -> some View {
    VStack(spacing: 16) {
      title

      if showsActionButtons {
        actionButtons
      }

      headerSection
      MetadataSection(model: model.metadata)

      if let progressCard = model.progressCard {
        ProgressCard(model: progressCard)
      }
      if let description = model.description {
        descriptionSection(description)
      }
      if let genres = model.genres, !genres.isEmpty {
        genresSection(genres)
      }
      if let tags = model.tags, !tags.isEmpty {
        tagsSection(tags)
      }
      if !model.tabs.isEmpty {
        contentTabsSection
      }
    }
    .buttonStyle(.borderless)
  }

  private var title: some View {
    var result = Text(model.title)
      .font(.title)
      .fontWeight(.bold)

    if model.flags.contains(.explicit) {
      result =
        result
        + Text(verbatim: " ")
        + Text(Image(systemName: "e.square.fill"))
        .font(.footnote)
        .baselineOffset(8)
        .foregroundStyle(.secondary)
    }

    if model.flags.contains(.abridged) {
      result =
        result
        + Text(verbatim: " ")
        + Text(Image(systemName: "a.square.fill"))
        .font(.footnote)
        .baselineOffset(8)
        .foregroundStyle(.secondary)
    }

    return VStack(alignment: .leading, spacing: 4) {
      result
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)

      if let subtitle = model.subtitle {
        Text(subtitle)
          .font(.title3)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var contentTabsSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.tabs.count > 1 {
        Picker("Content", selection: $selectedTabIndex) {
          ForEach(Array(model.tabs.enumerated()), id: \.offset) { index, tab in
            Text(tab.title).tag(index)
          }
        }
        .pickerStyle(.segmented)
      } else if let firstTab = model.tabs.first {
        Text(firstTab.title)
          .font(.headline)
      }

      if model.tabs.indices.contains(selectedTabIndex) {
        switch model.tabs[selectedTabIndex] {
        case .chapters(let chaptersModel):
          ChaptersContent(model: chaptersModel)
        case .tracks(let tracksModel):
          TracksContent(model: tracksModel)
        case .ebooks(let ebooksModel):
          EbooksContent(model: ebooksModel)
        case .sessions(let sessionsModel):
          SessionsContent(model: sessionsModel)
        }
      }
    }
    .onChange(of: model.tabs.count) { _, newCount in
      if selectedTabIndex >= newCount {
        selectedTabIndex = 0
      }
    }
  }

  private var coverDownloadProgress: Double? {
    if case .downloading(let progress) = model.downloadState {
      return progress
    }
    return nil
  }

  private func cover(offset: CGFloat) -> some View {
    ParallaxHeader(coordinateSpace: CoordinateSpaces.scrollView) {
      Cover(
        model: Cover.Model(
          url: model.coverURL,
          title: model.title,
          author: model.authors.map(\.name).joined(separator: ", "),
          progress: model.progress.audio > 0 ? model.progress.audio : model.progress.ebook,
          downloadProgress: coverDownloadProgress
        ),
        style: .plain
      )
      .zoomTransitionSource(id: "cover", in: coverNamespace)
      .shadow(radius: 4)
      .frame(width: 250, height: 250)
      .offset(y: offset / 2 - 8)
      .onTapGesture {
        guard model.coverURL != nil else { return }
        isShowingFullScreenCover = true
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        LazyImage(url: model.coverURL) { state in
          state.image?
            .resizable()
            .aspectRatio(contentMode: .fill)
            .blur(radius: 5)
            .opacity(0.3)
        }
      }
    }
  }

  private func simpleCover(width: CGFloat, showsActionButtons: Bool) -> some View {
    VStack {
      Cover(
        model: Cover.Model(
          url: model.coverURL,
          title: model.title,
          author: model.authors.map(\.name).joined(separator: ", "),
          progress: model.progress.audio > 0 ? model.progress.audio : model.progress.ebook,
          downloadProgress: coverDownloadProgress
        ),
        style: .plain
      )
      .zoomTransitionSource(id: "cover", in: coverNamespace)
      .aspectRatio(1, contentMode: .fit)
      .frame(maxWidth: width * 2 / 3, maxHeight: width * 2 / 3)
      .shadow(radius: 4)
      .padding()
      .onTapGesture {
        guard model.coverURL != nil else { return }
        isShowingFullScreenCover = true
      }

      if showsActionButtons {
        actionButtons
          .buttonStyle(.borderless)
          .frame(maxWidth: width * 2 / 3)
          .padding([.horizontal, .bottom])
      }
    }
    .frame(width: width)
    .frame(maxHeight: .infinity)
    .background {
      LazyImage(url: model.coverURL) { state in
        state.image?
          .resizable()
          .scaledToFill()
          .blur(radius: 5)
          .opacity(0.3)
      }
    }
    .ignoresSafeArea(edges: .vertical)
  }

  private var headerSection: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !model.authors.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("Authors")
            .font(.headline)

          FlowLayout(spacing: 4) {
            ForEach(model.authors, id: \.id) { author in
              NavigationLink(
                value: NavigationDestination.author(id: author.id, name: author.name, libraryID: model.libraryID)
              ) {
                Chip(
                  title: author.name,
                  icon: "person.circle.fill",
                  color: .blue
                )
                .accessibilityLabel("\(author.name) author")
              }
              .disabled(model.libraryID == nil)
            }
          }
        }
      }

      if model.metadata.hasAudio && !model.narrators.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("Narrators")
            .font(.headline)

          FlowLayout(spacing: 4) {
            ForEach(model.narrators, id: \.self) { narrator in
              NavigationLink(value: NavigationDestination.narrator(name: narrator, libraryID: model.libraryID)) {
                Chip(
                  title: narrator,
                  icon: "person.wave.2.fill",
                  color: .blue
                )
                .accessibilityLabel("\(narrator) narrator")
              }
              .disabled(model.libraryID == nil)
            }
          }
        }
      }

      if !model.series.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("Series")
            .font(.headline)

          FlowLayout(spacing: 4) {
            ForEach(model.series, id: \.id) { series in
              NavigationLink(
                value: NavigationDestination.series(id: series.id, name: series.name, libraryID: model.libraryID)
              ) {
                Chip(
                  title: series.sequence.isEmpty
                    ? series.name : "\(series.name) #\(series.sequence)",
                  icon: "square.stack.3d.up.fill",
                  color: .orange
                )
              }
              .disabled(model.libraryID == nil)
            }
          }
        }
      }
    }
    .textSelection(.enabled)
  }

  private var actionButtons: some View {
    VStack(spacing: 12) {
      if model.metadata.hasAudio {
        playButton
      }

      if isNarrationButtonVisible {
        Button(action: model.onDownloadTapped) {
          narrationButtonLabel
            .frame(maxWidth: .infinity)
            .padding()
            .background {
              actionBackground(progress: coverDownloadProgress)
                .animation(.linear(duration: 0.5), value: coverDownloadProgress)
            }
            .foregroundColor(.white)
            .cornerRadius(12)
        }
        .disabled(model.isPreparingNarration)
      }

      if model.metadata.isEbook {
        Button(action: model.onReadTapped) {
          Label("Read", systemImage: "book.fill")
            .frame(maxWidth: .infinity)
            .padding()
            .background {
              actionBackground(progress: model.progress.ebook)
            }
            .foregroundColor(.white)
            .cornerRadius(12)
        }
      }
    }
  }

  private var playButton: some View {
    Button(action: model.onPlayTapped) {
      Label(
        playButtonText,
        systemImage: model.isPlaying ? "pause.fill" : "play.fill"
      )
      .frame(maxWidth: .infinity)
      .padding()
      .background {
        actionBackground(progress: model.progress.audio)
      }
      .foregroundColor(.white)
      .cornerRadius(12)
    }
  }

  private var isNarrationButtonVisible: Bool {
    model.metadata.narrationSize != nil && !model.metadata.hasAudio
      && (model.downloadState != .downloaded || model.isPreparingNarration)
  }

  @ViewBuilder
  private var narrationButtonLabel: some View {
    if model.isPreparingNarration {
      Label {
        Text("Preparing Narration…")
      } icon: {
        ProgressView()
          .tint(.white)
      }
    } else if case .downloading = model.downloadState {
      Label("Downloading…", systemImage: "arrow.down.circle")
    } else {
      Label("Download to Listen", systemImage: "arrow.down.circle")
    }
  }

  private var playButtonText: LocalizedStringResource {
    if model.isPlaying {
      "Pause"
    } else if model.progressCard?.isFinished == true {
      "Listen Again"
    } else if model.progress.audio > 0 {
      "Continue Listening"
    } else {
      "Play"
    }
  }

  @ViewBuilder
  func actionBackground(progress: Double?) -> some View {
    if let progress, progress >= 0.01 {
      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          Color.accentColor.opacity(0.6)

          Rectangle()
            .fill(Color.accentColor)
            .frame(width: geometry.size.width * progress)
        }
      }
    } else {
      Color.accentColor
    }
  }

  private func genresSection(_ genres: [String]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Genres")
        .font(.headline)

      FlowLayout(spacing: 4) {
        ForEach(genres, id: \.self) { genre in
          NavigationLink(value: NavigationDestination.genre(name: genre, libraryID: model.libraryID)) {
            Chip(
              title: genre,
              icon: "theatermasks.fill",
              color: .gray
            )
          }
          .disabled(model.libraryID == nil)
        }
      }
    }
  }

  private func tagsSection(_ tags: [String]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Tags")
        .font(.headline)

      FlowLayout(spacing: 4) {
        ForEach(tags, id: \.self) { tag in
          NavigationLink(value: NavigationDestination.tag(name: tag, libraryID: model.libraryID)) {
            Chip(
              title: tag,
              icon: "tag.fill",
              color: .gray
            )
          }
          .disabled(model.libraryID == nil)
        }
      }
    }
  }

  private func descriptionSection(_ description: String) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Description")
        .font(.headline)

      ZStack(alignment: .bottom) {
        RichText(
          html: description,
          configuration: Configuration(
            customCSS: "body { font: -apple-system-subheadline; }"
          )
        )
        .frame(maxHeight: isDescriptionExpanded ? nil : 180, alignment: .top)
        .contentShape(.rect)
        .clipped()
        .allowsHitTesting(false)

        if !isDescriptionExpanded {
          LinearGradient(
            colors: [.clear, theme.colors.background.page],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 60)
          .accessibilityHidden(true)
        }
      }
    }
    .contentShape(.rect)
    .onTapGesture {
      withAnimation(.easeInOut(duration: 0.25)) {
        isDescriptionExpanded.toggle()
      }
    }
    .textSelection(.enabled)
  }
}

extension BookDetailsView {
  private var sharePreview: SharePreview<Image, Never> {
    SharePreview(model.title, image: model.shareCoverImage ?? Image(systemName: "book.closed"))
  }

  @ViewBuilder
  private var shareActions: some View {
    if model.shareItems.count == 1, let item = model.shareItems.first {
      Divider()

      ShareLink(item: item, preview: sharePreview) {
        Label("Open Book in…", systemImage: "square.and.arrow.up")
      }
    } else if !model.shareItems.isEmpty {
      Divider()

      Menu {
        ForEach(model.shareItems) { item in
          ShareLink(item: item, preview: sharePreview) {
            Label(item.label, systemImage: item.icon)
          }
        }
      } label: {
        Label("Open Book in…", systemImage: "square.and.arrow.up")
      }
    }
  }

  @ViewBuilder
  private var ereaderDevices: some View {
    if model.actions.contains(.sendToEbook) {
      Divider()

      Menu {
        ForEach(model.ereaderDevices, id: \.self) { device in
          Button(device) {
            model.onSendToEbookTapped(device)
          }
        }
      } label: {
        Label("Send Ebook to", systemImage: "paperplane")
      }
    }
  }
}

extension BookDetailsView {
  @Observable
  class Model: ObservableObject {
    struct Flags: OptionSet {
      let rawValue: Int

      static let explicit = Flags(rawValue: 1 << 0)
      static let abridged = Flags(rawValue: 1 << 1)
    }

    struct Actions: OptionSet {
      let rawValue: Int

      static let addToCollection = Actions(rawValue: 1 << 0)
      static let viewBookmarks = Actions(rawValue: 1 << 1)
      static let addToQueue = Actions(rawValue: 1 << 2)
      static let removeFromQueue = Actions(rawValue: 1 << 3)
      static let markAsFinished = Actions(rawValue: 1 << 4)
      static let resetProgress = Actions(rawValue: 1 << 5)
      static let writeNFCTag = Actions(rawValue: 1 << 6)
      static let sendToEbook = Actions(rawValue: 1 << 8)
      static let downloadToWatch = Actions(rawValue: 1 << 9)
    }

    let bookID: String
    var libraryID: String?
    var title: String
    var subtitle: String?
    var authors: [Author]
    var narrators: [String]
    var series: [Series]
    var coverURL: URL?
    var progress: (audio: Double, ebook: Double)
    var downloadState: DownloadManager.DownloadState
    var isLoading: Bool
    var isPlaying: Bool
    var shareItems: [BookShareItem] = []
    var shareCoverImage: Image? { nil }
    var flags: Flags
    var error: String?
    var genres: [String]?
    var tags: [String]?
    var description: String?
    var actions: Actions
    var bookmarks: BookmarkViewerSheet.Model?
    var ereaderDevices: [String]
    var ebookReader: EbookReaderView.Model?
    var isPreparingNarration = false

    var tabs: [ContentTab]
    var metadata: MetadataSection.Model
    var progressCard: ProgressCard.Model?

    func onAppear() {}
    func onPlayTapped() {}
    func onReadTapped() {}
    func onDownloadTapped() {}
    func onMarkFinishedTapped() {}
    func onResetProgressTapped() {}
    func onWriteTagTapped() {}
    func onSendToEbookTapped(_ device: String) {}
    func onAddToQueueTapped() {}
    func onRemoveFromQueueTapped() {}
    func onDownloadToWatchTapped() {}

    init(
      bookID: String,
      libraryID: String? = nil,
      title: String = "",
      subtitle: String? = nil,
      authors: [Author] = [],
      narrators: [String] = [],
      series: [Series] = [],
      coverURL: URL? = nil,
      progress: (audio: Double, ebook: Double) = (0, 0),
      downloadState: DownloadManager.DownloadState = .downloaded,
      isLoading: Bool = true,
      isCurrentlyPlaying: Bool = false,
      flags: Flags = [],
      error: String? = nil,
      genres: [String]? = nil,
      tags: [String]? = nil,
      description: String? = nil,
      actions: Actions = [],
      bookmarks: BookmarkViewerSheet.Model? = nil,
      ereaderDevices: [String] = [],
      ebookReader: EbookReaderView.Model? = nil,
      tabs: [ContentTab],
      metadata: MetadataSection.Model = .init(),
      progressCard: ProgressCard.Model? = nil
    ) {
      self.bookID = bookID
      self.libraryID = libraryID
      self.title = title
      self.subtitle = subtitle
      self.authors = authors
      self.narrators = narrators
      self.series = series
      self.coverURL = coverURL
      self.progress = progress
      self.downloadState = downloadState
      self.isLoading = isLoading
      self.isPlaying = isCurrentlyPlaying
      self.flags = flags
      self.error = error
      self.genres = genres
      self.tags = tags
      self.description = description
      self.actions = actions
      self.bookmarks = bookmarks
      self.ereaderDevices = ereaderDevices
      self.ebookReader = ebookReader
      self.tabs = tabs
      self.metadata = metadata
      self.progressCard = progressCard
    }
  }
}

extension BookDetailsView.Model {
  enum ContentTab {
    case chapters(ChaptersContent.Model)
    case tracks(TracksContent.Model)
    case ebooks(EbooksContent.Model)
    case sessions(SessionsContent.Model)

    var title: LocalizedStringResource {
      switch self {
      case .chapters: "Chapters"
      case .tracks: "Tracks"
      case .ebooks: "eBooks"
      case .sessions: "Sessions"
      }
    }
  }

  struct Author {
    let id: String
    let name: String
  }

  struct Series {
    let id: String
    let name: String
    let sequence: String
  }
}

extension BookDetailsView.Model {
  static var mock: BookDetailsView.Model {
    let chapters: [ChaptersContent.Chapter] = [
      .init(id: 1, start: 0, end: 1000, title: "001", status: .completed),
      .init(id: 2, start: 1001, end: 2000, title: "002", status: .completed),
      .init(id: 3, start: 2001, end: 3000, title: "003", status: .current),
      .init(id: 4, start: 3001, end: 4000, title: "004", status: .remaining),
      .init(id: 5, start: 4001, end: 5000, title: "005", status: .remaining),
      .init(id: 6, start: 5001, end: 6000, title: "006", status: .remaining),
    ]

    let tracks: [Track] = [
      .init(
        index: 1,
        startOffset: 0,
        duration: 45000,
        filename: "The Lord of the Rings.m4b",
        size: 552_003_086,
        bitRate: 128000,
        codec: "aac"
      )
    ]

    return BookDetailsView.Model(
      bookID: "mock-id",
      title: "The Lord of the Rings",
      authors: [
        Author(id: "author-1", name: "J.R.R. Tolkien")
      ],
      narrators: ["Rob Inglis"],
      series: [
        Series(id: "series-1", name: "The Lord of the Rings", sequence: "1")
      ],
      coverURL: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg"),
      progress: (0.45, 0),
      downloadState: .downloaded,
      isLoading: false,
      flags: [.explicit],
      description:
        "As the Colony continues to develop and thrive, there's too much to do! Territory to seize, nests to build, Champions to train! Anthony will have his mandibles full trying to teach his new protege Brilliant while trying to keep a war from breaking out with the ka'armodo. However, when the Mother Tree comes looking for his help against a particular breed of monster, there is no way he can refuse. After all, no ant can resist a fight against their ancient nemesis... the Termite! Book 7 of the hit monster-evolution LitRPG series with nearly 30 Million views on Royal Road. Grab your copy today!",
      tabs: [
        .chapters(ChaptersContent.Model(chapters: chapters)),
        .tracks(TracksContent.Model(tracks: tracks)),
      ],
      metadata: .init(
        durationText: "12hr 30min",
        hasAudio: true
      ),
      progressCard: .init(
        progress: 0.45,
        timeRemaining: 24720,
        startedAt: Calendar.current.date(byAdding: .day, value: -10, to: Date())!
      )
    )
  }
}

#Preview {
  NavigationStack {
    BookDetailsView(model: .mock)
  }
}

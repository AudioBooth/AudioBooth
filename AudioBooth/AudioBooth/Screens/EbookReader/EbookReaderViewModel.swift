import API
import Combine
import Foundation
import Logging
import Models
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit
import WebKit

final class EbookReaderViewModel: EbookReaderView.Model {
  enum Source {
    case local(url: URL, bookID: String)
    case book(Book)
    case temporary(URL)
  }

  private let source: Source
  var bookID: String? {
    switch source {
    case .local(_, let bookID): return bookID
    case .book(let book): return book.id
    case .temporary: return nil
    }
  }
  private(set) var publication: Publication?
  private(set) var navigator: (any Navigator)?
  private var lastProgressUpdate: Date?
  private var hasUnsyncedProgress = false
  private let audiobookshelf = Audiobookshelf.shared
  private var temporaryFileURL: URL?
  private var publicationIndex = PublicationIndex()
  private var positions: [Locator] { publicationIndex.positions }

  var pendingReadAlongDecorations: [Decoration]?
  var lastReadAlongDecorationAt: Date?
  var lastLeadingDecorationKey: String?
  var lastDecorationAuditAt: Date?
  var readAlongDecorationTask: Task<Void, Never>?

  var pendingReadAlongNavigation: Locator?
  var readAlongNavigationTask: Task<Void, Never>?
  var readerSuspendedAt: Date?
  var mediaOverlayLoad: Task<Void, Never>?
  var mediaOverlayTimeline: MediaOverlayTimeline?
  var mediaOverlayClipIndex: Int?
  var mediaOverlayFollowTask: Task<Void, Never>?
  var mediaOverlayRetargetTask: Task<Void, Never>?
  var hasPositionedReader = false
  var isNarrationImported = false

  private var catchUpCheck: Task<Void, Never>?
  private var cancellables = Set<AnyCancellable>()
  private var autoScrollTask: Task<Void, Never>?
  private var restoreLocationTask: Task<Void, Never>?
  private var locationBeforeResize: Locator?
  private var isAutoScrollPaused: Bool = false
  weak var currentScrollView: UIScrollView?

  private let publicationLoader = EbookPublicationLoader()

  init(source: Source) {
    self.source = source
    super.init()
    hasAudiobook =
      switch source {
      case .local(_, let bookID): (try? LocalBook.fetch(bookID: bookID))?.mediaType.contains(.audiobook) == true
      case .book(let book): book.mediaType.contains(.audiobook)
      case .temporary: false
      }
    cover = EbookCoverViewModel(preferences: preferences)
    observeChanges()
  }

  func observeChanges() {
    preferences.objectWillChange
      .sink { [weak self] _ in
        self?.objectWillChange.send()
      }
      .store(in: &cancellables)

    preferences.objectWillChange
      .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
      .sink { [weak self] _ in
        guard let self else { return }
        self.applyPreferences(self.preferences)
        self.updateProgressHeaderInset()
        self.updateMiniPlayerInset()
        self.updateAutoScroll()
        self.syncReadAlongPreferences()
      }
      .store(in: &cancellables)

    PlayerManager.shared.$current
      .map { $0 != nil }
      .removeDuplicates()
      .sink { [weak self] hasPlayer in
        guard let self else { return }
        updateMiniPlayerInset(hasPlayer: hasPlayer)
        if !hasPlayer {
          isPlayerPresented = false
        }
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
      .sink { [weak self] _ in
        self?.catchUpCheck?.cancel()
        self?.suspendReadAlong()
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
      .sink { [weak self] _ in
        self?.resumeReadAlong()
      }
      .store(in: &cancellables)
  }

  override func onShowControlsChanged(_ isVisible: Bool) {
    isAutoScrollPaused = isVisible
    updateAutoScroll()

    if isVisible, readAlong == nil {
      supportsReadAlong = isReadAlongSupported
      refreshCatchUpOffer()
    }
  }

  override func onReaderSizeChanged() {
    guard let navigator, !preferences.scroll else { return }
    guard let locator = locationBeforeResize ?? navigator.currentLocation else { return }
    locationBeforeResize = locator

    restoreLocationTask?.cancel()
    restoreLocationTask = Task {
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      locationBeforeResize = nil
      await navigator.go(to: locator, options: NavigatorGoOptions(animated: false))
    }
  }

  func updateAutoScroll() {
    if preferences.autoScrollSpeed > 0 && preferences.scroll && !isAutoScrollPaused
      && readAlong?.status.isActive != true && !isFollowingMediaOverlay
    {
      startAutoScroll()
    } else {
      stopAutoScroll()
    }
  }

  override func onAppear() {
    PlayerManager.shared.isReaderOpen = true
    if #available(iOS 26.0, *), preferences.showMiniPlayer {
      switchToAudiobookIfIdle()
    }
    Task {
      await loadEbook()
    }
  }

  override func onDisappear() {
    if hasUnsyncedProgress {
      lastProgressUpdate = nil
      syncProgressToServer(progress)
    }
    catchUpCheck?.cancel()
    mediaOverlayRetargetTask?.cancel()
    stopFollowingMediaOverlay()
    stopAutoScroll()
    NarrationProgressSync.openReaderBookID = nil
    PlayerManager.shared.isReaderOpen = false
    cleanupTemporaryFile()
  }

  override func onReadAlongTapped() {
    if mediaOverlayTimeline != nil {
      toggleMediaOverlayReadAlong()
      return
    }

    if let mediaOverlayLoad {
      Task {
        await mediaOverlayLoad.value
        if supportsReadAlong {
          onReadAlongTapped()
        }
      }
      return
    }

    catchUpMessage = nil
    toggleReadAlong()
    updateAutoScroll()
  }

  override func onCatchUpTapped() {
    catchUpToNarration()
  }

  override func onNowPlayingTapped() {
    switchToAudiobookIfIdle()
    guard PlayerManager.shared.current != nil else { return }
    isPlayerPresented = true
  }

  private func switchToAudiobookIfIdle() {
    let playerManager = PlayerManager.shared
    guard hasAudiobook, !playerManager.isPlaying, playerManager.current?.id != bookID else { return }

    switch source {
    case .local:
      if let bookID, let localBook = try? LocalBook.fetch(bookID: bookID) {
        playerManager.setCurrent(localBook)
      }
    case .book(let book):
      playerManager.setCurrent(book)
    case .temporary:
      break
    }
  }

  override func onMiniPlayerTapped() {
    isPlayerPresented = true
  }

  override func onCatchUpDismissed(_ scope: PositionSyncOffer.Dismissal) {
    catchUpMessage = nil
    catchUpCheck?.cancel()
    dismissCatchUpOffer(scope)
  }

  private func refreshCatchUpOffer() {
    guard #available(iOS 26.0, *) else { return }

    guard catchUpCheck == nil, catchUpMessage == nil, readAlong == nil, mediaOverlayLoad == nil,
      UserPreferences.shared.positionSyncOffers
    else {
      return
    }

    guard let bookID, supportsReadAlong, matchingSession() != nil,
      let progress = try? MediaProgress.fetch(bookID: bookID),
      PositionSyncOffer.needsCheck(
        .toEbook,
        bookID: bookID,
        audioTime: progress.currentTime,
        ebookProgress: progress.ebookProgress ?? 0
      ),
      PositionSyncOffer.dismissal(
        .toEbook,
        bookID: bookID,
        at: audioFraction(of: progress),
        duration: progress.duration
      ) == nil,
      let localBook = try? LocalBook.fetch(bookID: bookID)
    else {
      return
    }

    let context = BookSyncContext(localBook: localBook)
    guard context.isDownloaded, context.hasEbook else { return }

    let audioTime = progress.currentTime
    let ebookProgress = progress.ebookProgress ?? 0
    catchUpCheck = Task { [weak self] in
      defer { self?.catchUpCheck = nil }

      await self?.verifyCatchUpOffer(context, audioTime: audioTime)

      guard !Task.isCancelled else { return }
      PositionSyncOffer.recordCheck(
        .toEbook,
        bookID: bookID,
        audioTime: audioTime,
        ebookProgress: ebookProgress
      )
    }
  }

  @available(iOS 26.0, *)
  private func verifyCatchUpOffer(
    _ context: BookSyncContext,
    audioTime: TimeInterval
  ) async {
    let alignment = await PositionSyncCheck.measure(context: context, audioTime: audioTime)
    guard !Task.isCancelled else { return }

    guard let alignment else {
      AppLogger.readAlong.info("Catch Up: the narration could not be placed in the ebook")
      return
    }

    guard alignment.isAudioAhead else {
      AppLogger.readAlong.info("Catch Up: the ebook is already where the narrator is")
      return
    }

    let pages = alignment.pages(over: positions.count)
    if pages >= 1 {
      catchUpMessage = "The audiobook is about ^[\(pages) page](inflect: true) ahead."
      return
    }

    let ahead: String = Duration.seconds(alignment.seconds(over: context.duration))
      .formatted(.units(allowed: [.hours, .minutes], width: .wide))
    catchUpMessage = "You've listened about \(ahead) further than you've read."
  }

  func recordCatchUpAccepted() {
    guard let bookID, let progress = try? MediaProgress.fetch(bookID: bookID) else { return }

    PositionSyncOffer.recordCheck(
      .toEbook,
      bookID: bookID,
      audioTime: progress.currentTime,
      ebookProgress: progress.ebookProgress ?? 0
    )
  }

  private func dismissCatchUpOffer(_ scope: PositionSyncOffer.Dismissal) {
    guard let bookID, let progress = try? MediaProgress.fetch(bookID: bookID) else { return }
    PositionSyncOffer.dismiss(
      .toEbook,
      bookID: bookID,
      at: audioFraction(of: progress),
      scope: scope
    )
  }

  private func audioFraction(of progress: MediaProgress) -> Double {
    guard progress.duration > 0, progress.duration.isFinite else { return 0 }
    return progress.currentTime / progress.duration
  }

  private func loadEbook() async {
    do {
      isLoading = true
      error = nil

      let localURL: URL
      switch source {
      case .local(let url, let bookID):
        localURL = url
        NarrationImporter.shared.importIfNeeded(bookID: bookID)

      case .book(let book):
        localURL = try await downloadEbook(book)

      case .temporary(let remoteURL):
        localURL = try await downloadTemporaryFile(from: remoteURL)
        temporaryFileURL = localURL
      }

      let publication = try await publicationLoader.open(at: localURL)
      NarrationProgressSync.openReaderBookID = bookID

      self.publication = publication
      self.supportsSettings = publication.conforms(to: .epub)
      self.supportsSearch = publication.isSearchable
      self.publicationIndex = PublicationIndex(
        publication: publication,
        positions: (try? await publication.positions().get()) ?? []
      )

      let initialLocation: Locator?
      if let bookID {
        let mediaProgress = try? MediaProgress.fetch(bookID: bookID)

        if let locationString = mediaProgress?.ebookLocation,
          let locator = try? Locator(jsonString: locationString)
        {
          initialLocation = locator
          AppLogger.viewModel.info("Restored from ebookLocation")
        } else {
          let ebookProgress = mediaProgress?.ebookProgress.flatMap { $0 > 0 ? $0 : nil }
          let progress = ebookProgress ?? MediaProgress.progress(for: bookID)
          initialLocation = await publication.locate(progression: progress)
          AppLogger.viewModel.info("Restored from ebookProgress: \(progress)")
        }
      } else {
        initialLocation = nil
      }

      let navigator = try createNavigator(
        for: publication,
        initialLocation: initialLocation
      )
      self.navigator = navigator
      self.readerViewController = navigator as? UIViewController

      if navigator is EPUBNavigatorViewController {
        backgroundColor = themeBackgroundColor
        textColor = themeTextColor
      }

      if publication.conforms(to: .epub), publication.metadata.layout != .fixed,
        let epubNavigator = navigator as? EPUBNavigatorViewController
      {
        chapterProgress = ChapterProgressViewModel(
          navigator: epubNavigator,
          publication: publication,
          publicationIndex: publicationIndex,
          preferences: preferences
        )
      }
      updateProgressHeaderInset()
      updateMiniPlayerInset()

      updateProgress()
      updateCurrentChapterIndex()
      setupMediaOverlay(for: publication)
      supportsReadAlong = isReadAlongSupported
      refreshCatchUpOffer()

      await setupChapters()
      (chapterProgress as? ChapterProgressViewModel)?.chapters = chapters

      await (cover as? EbookCoverViewModel)?.load(publication)

      isLoading = false
      updateAutoScroll()
    } catch {
      AppLogger.viewModel.error("Failed to load ebook: \(error)")
      self.error = "Failed to load ebook. Please try again."
      cover = nil
      isLoading = false
    }
  }

  private func createNavigator(
    for publication: Publication,
    initialLocation: Locator?
  ) throws -> any Navigator {
    if publication.conforms(to: .epub) || publication.conforms(to: .divina) {
      let navigator = try EPUBNavigatorViewController(
        publication: publication,
        initialLocation: initialLocation,
        config: EPUBNavigatorViewController.Configuration(
          preferences: epubPreferences(for: publication),
          editingActions: editingActions,
          contentInset: [
            .compact: (top: 40, bottom: 0),
            .regular: (top: 40, bottom: 0),
          ],
          decorationTemplates: HTMLDecorationTemplate.defaultTemplates(experimentalPositioning: true)
        )
      )
      navigator.delegate = self
      return navigator
    } else if publication.conforms(to: .pdf) {
      let navigator = try PDFNavigatorViewController(
        publication: publication,
        initialLocation: initialLocation,
        config: .init()
      )
      navigator.delegate = self
      return navigator
    } else {
      throw EbookError.unsupportedFormat
    }
  }

  private var editingActions: [EditingAction] {
    guard #available(iOS 26.0, *), let bookID,
      let localBook = try? LocalBook.fetch(bookID: bookID)
    else {
      return EditingAction.defaultActions
    }

    let context = BookSyncContext(localBook: localBook)
    guard context.isDownloaded, context.hasEbook else { return EditingAction.defaultActions }

    let playFromHere = EditingAction(
      title: String(localized: "Play From Here"),
      action: #selector(EPUBNavigatorViewController.playFromHere(_:))
    )
    return EditingAction.defaultActions + [playFromHere]
  }

  func playFromHere() {
    guard let selectable = navigator as? SelectableNavigator,
      let locator = selectable.currentSelection?.locator,
      let bookID,
      let localBook = try? LocalBook.fetch(bookID: bookID)
    else {
      return
    }

    selectable.clearSelection()

    let context = BookSyncContext(localBook: localBook, ebookLocation: try? locator.jsonString())
    let model = PositionSyncViewModel(context: context, playsFromHere: true)
    model.onFinished = { [weak self] in
      self?.positionSync = nil
    }
    positionSync = model
  }

  private func updateProgress() {
    guard let navigator = navigator else { return }
    if let progression = navigator.currentLocation?.locations.totalProgression {
      progress = progression
    }
    if let current = navigator.currentLocation?.locations.position, !positions.isEmpty {
      page = (current: current, total: positions.count)
    } else {
      page = nil
    }
  }

  private func updateProgressHeaderInset() {
    let isVisible = chapterProgress != nil && preferences.showProgressHeader
    let bottomPadding = preferences.scroll ? 0 : ChapterProgressView.pagedBottomPadding
    let top = isVisible ? ChapterProgressView.topPadding + ChapterProgressView.height + bottomPadding : 0
    guard let readerViewController, readerViewController.additionalSafeAreaInsets.top != top else { return }
    readerViewController.additionalSafeAreaInsets.top = top
  }

  private func updateMiniPlayerInset(hasPlayer: Bool = PlayerManager.shared.current != nil) {
    guard #available(iOS 26.0, *) else { return }
    let isVisible = hasPlayer && preferences.showMiniPlayer
    let bottom = isVisible ? EbookReaderView.miniPlayerHeight : 0
    guard let readerViewController, readerViewController.additionalSafeAreaInsets.bottom != bottom else { return }
    readerViewController.additionalSafeAreaInsets.bottom = bottom
  }

  private var themeBackgroundColor: SwiftUI.Color {
    guard let epubNavigator = navigator as? EPUBNavigatorViewController else { return .clear }
    return SwiftUI.Color(uiColor: epubNavigator.settings.effectiveBackgroundColor.uiColor)
  }

  private var themeTextColor: SwiftUI.Color? {
    guard let epubNavigator = navigator as? EPUBNavigatorViewController else { return nil }
    let settings = epubNavigator.settings
    return SwiftUI.Color(uiColor: (settings.textColor ?? settings.theme.contentColor).uiColor)
  }

  private func setupChapters() async {
    guard let publication = publication else { return }

    if let toc = try? await publication.tableOfContents().get(), !toc.isEmpty {
      let chapterItems = flattenTOC(toc)

      let chaptersModel = EbookChapterPickerViewModel(chapters: chapterItems)
      chaptersModel.onChapterSelected = { [weak self] chapter in
        self?.navigateToChapter(chapter)
      }

      self.chapters = chaptersModel
      updateCurrentChapterIndex()
    }
  }

  private func flattenTOC(
    _ links: [ReadiumShared.Link],
    level: Int = 0
  ) -> [EbookChapterPickerSheet.Model.Chapter] {
    links.flatMap { link in
      let id = link.url().string
      let chapter = EbookChapterPickerSheet.Model.Chapter(
        id: id,
        title: link.title ?? "Untitled",
        link: link,
        level: level,
        pageNumber: pageNumber(forChapterID: id),
        resourceIndex: publicationIndex.readingOrderIndex(of: link.url())
      )
      return [chapter] + flattenTOC(link.children, level: level + 1)
    }
  }

  private func pageNumber(forChapterID id: String) -> Int? {
    guard !id.contains("#") else { return nil }
    return publicationIndex.firstPosition(in: id)
  }

  private func updateCurrentChapterIndex() {
    guard let chapters, let navigator else { return }
    guard let current = navigator.currentLocation?.href,
      let currentResourceIndex = publicationIndex.readingOrderIndex(of: current)
    else { return }

    let index =
      chapters.chapters.lastIndex(where: { chapter in
        guard let chapterResourceIndex = chapter.resourceIndex else { return false }
        return chapterResourceIndex <= currentResourceIndex
      }) ?? 0
    chapters.currentIndex = index
  }

  private func navigateToChapter(_ chapter: EbookChapterPickerSheet.Model.Chapter) {
    guard let navigator else {
      AppLogger.viewModel.error("Navigator or publication not available")
      return
    }

    Task {
      AppLogger.viewModel.info("Navigating to chapter: \(chapter.title) - \(chapter.link.href)")
      await navigator.go(to: chapter.link)
    }
  }

  override func onTableOfContentsTapped() {
    chapters?.isPresented = true
  }

  override func onSettingsTapped() {
    AppLogger.viewModel.info("Settings tapped")
  }

  override func onProgressTapped() {
    guard page != nil else { return }
    preferences.progressDisplay = preferences.progressDisplay == .percent ? .page : .percent
  }

  override func onSearchTapped() {
    guard let publication else { return }

    let searchViewModel = EbookSearchViewModel(publication: publication)

    searchViewModel.onResultSelected = { [weak self] locator, index in
      self?.navigateToSearchResult(locator: locator)
      self?.highlightSearchResult(locator: locator)
      self?.search = nil
    }

    searchViewModel.onDismissed = { [weak self] in
      self?.clearSearchHighlights()
      self?.search = nil
    }

    search = searchViewModel
  }

  override func onPreferencesChanged(_ preferences: EbookReaderPreferences) {
    AppLogger.viewModel.info("Applying preferences")
    applyPreferences(preferences)
  }

  override func onTapLeft() {
    Task {
      await navigator?.goBackward()
    }
  }

  override func onTapRight() {
    Task {
      if isAtEndOfBook {
        await finishBook()
      } else {
        await navigator?.goForward()
      }
    }
  }

  private var isAtEndOfBook: Bool {
    guard
      let position = navigator?.currentLocation?.locations.position,
      !positions.isEmpty
    else {
      return false
    }

    return position >= positions.count
  }

  private func finishBook() async {
    guard let bookID else { return }

    do {
      try MediaProgress.markAsFinished(for: bookID)
      try await audiobookshelf.progress.markAsFinished(bookID: bookID)
    } catch {
      AppLogger.viewModel.error("Failed to mark ebook as finished: \(error)")
    }
  }

  override func onAutoScrollPlayPauseTapped() {
    isAutoScrollPaused.toggle()
    updateAutoScroll()
  }

  private func startAutoScroll() {
    guard let vc = navigator as? UIViewController else { return }
    stopAutoScroll()
    updateCurrentScrollView(in: vc.view)
    autoScrollTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        let speed = preferences.autoScrollSpeed
        let targetDelta = CGFloat(speed * 20) * 0.016
        let delta = max(targetDelta, 0.25)
        let sleepMs = Int(delta / max(CGFloat(speed * 20), 0.001) * 1000)
        try? await Task.sleep(for: .milliseconds(max(sleepMs, 16)))
        if Task.isCancelled { break }
        if let scrollView = currentScrollView {
          let maxOffset = scrollView.contentSize.height - scrollView.frame.size.height + scrollView.contentInset.bottom
          guard scrollView.contentOffset.y < maxOffset else { continue }
          scrollView.contentOffset.y = min(
            scrollView.contentOffset.y + delta,
            maxOffset
          )
        }
      }
    }
  }

  private func stopAutoScroll() {
    autoScrollTask?.cancel()
    autoScrollTask = nil
  }

  func updateCurrentScrollView(in view: UIView) {
    var best: (WKWebView, CGFloat)?
    let mid = view.window?.bounds.midX ?? 0
    findWebViews(in: view) { wv in
      let dist = abs(wv.convert(wv.bounds, to: wv.window).midX - mid)
      if best == nil || dist < best!.1 { best = (wv, dist) }
    }
    currentScrollView = best?.0.scrollView
  }

  private func findWebViews(in view: UIView, _ collect: (WKWebView) -> Void) {
    if let wv = view as? WKWebView { collect(wv) }
    for sub in view.subviews { findWebViews(in: sub, collect) }
  }

  private func applyPreferences(_ preferences: EbookReaderPreferences) {
    guard let epubNavigator = navigator as? EPUBNavigatorViewController else {
      AppLogger.viewModel.info("PDF navigator doesn't support preferences yet")
      return
    }

    epubNavigator.submitPreferences(epubPreferences(for: publication))
    backgroundColor = themeBackgroundColor
    textColor = themeTextColor
  }

  private func epubPreferences(for publication: Publication?) -> EPUBPreferences {
    var prefs = preferences.toEPUBPreferences(colorScheme: systemColorScheme)
    if publication?.metadata.layout != .fixed {
      prefs.spread = .never
    }
    return prefs
  }

  private var systemColorScheme: ColorScheme {
    UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light
  }

  private func navigateToSearchResult(locator: Locator) {
    guard let navigator else { return }

    Task {
      await navigator.go(to: locator, options: NavigatorGoOptions(animated: true))
      AppLogger.viewModel.info("Navigated to search result")
    }
  }

  private func highlightSearchResult(locator: Locator) {
    guard let decorableNavigator = navigator as? DecorableNavigator else {
      return
    }

    let decoration = Decoration(
      id: "selectedSearchResult",
      locator: locator,
      style: .highlight(tint: .yellow, isActive: false)
    )

    decorableNavigator.apply(decorations: [decoration], in: "search")
    AppLogger.viewModel.info("Applied search result highlight")
  }

  private func clearSearchHighlights() {
    guard let decorableNavigator = navigator as? DecorableNavigator else {
      return
    }

    decorableNavigator.apply(decorations: [], in: "search")
    AppLogger.viewModel.info("Cleared search highlights")
  }

  private var minimumSecondsBetweenProgressSyncs: TimeInterval {
    readAlong?.status == .following || isFollowingMediaOverlay ? 15 : 1
  }

  private func syncProgressToServer(_ progress: Double) {
    guard let bookID else { return }

    var location = navigator?.currentLocation
    location?.locations.totalProgression = nil

    let ebookLocation = try? location?.jsonString()

    try? MediaProgress.updateEbookProgress(
      for: bookID,
      ebookProgress: progress,
      ebookLocation: ebookLocation
    )

    let now = Date()
    if let lastUpdate = lastProgressUpdate,
      now.timeIntervalSince(lastUpdate) < minimumSecondsBetweenProgressSyncs
    {
      hasUnsyncedProgress = true
      return
    }

    lastProgressUpdate = now
    hasUnsyncedProgress = false

    Task {
      do {
        try await audiobookshelf.progress.update(
          bookID: bookID,
          ebookProgress: progress,
          ebookLocation: ebookLocation
        )
        AppLogger.viewModel.debug("Synced ebook progress: \(progress)")
      } catch {
        AppLogger.viewModel.error("Failed to sync ebook progress: \(error)")
      }
    }
  }
}

extension EbookReaderViewModel {
  enum EbookError: Error {
    case unsupportedFormat
    case downloadFailed
  }
}

extension EbookReaderViewModel {
  private func downloadEbook(_ book: Book) async throws -> URL {
    DownloadManager.shared.startDownload(book, kind: .ebook)

    for await _ in DownloadManager.shared.$downloadStates.values {
      if let path = (try? LocalBook.fetch(bookID: book.id))?.ebookLocalPath {
        return path
      }

      let request = try? DownloadRequest.fetch(itemID: book.id)

      guard let request, !request.hasFailed else {
        throw EbookError.downloadFailed
      }
    }

    throw EbookError.downloadFailed
  }

  private func downloadTemporaryFile(from url: URL) async throws -> URL {
    var request = URLRequest(url: url)
    for (key, value) in audiobookshelf.authentication.server?.customHeaders ?? [:] {
      request.setValue(value, forHTTPHeaderField: key)
    }

    let (tempURL, response) = try await URLSession.shared.download(for: request)

    if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
      try? FileManager.default.removeItem(at: tempURL)
      throw EbookError.downloadFailed
    }

    let tempDirectory = FileManager.default.temporaryDirectory
    let fileName = url.lastPathComponent
    let destinationURL = tempDirectory.appendingPathComponent(fileName)

    if FileManager.default.fileExists(atPath: destinationURL.path) {
      try FileManager.default.removeItem(at: destinationURL)
    }

    try FileManager.default.moveItem(at: tempURL, to: destinationURL)

    return destinationURL
  }

  private func cleanupTemporaryFile() {
    guard let tempURL = temporaryFileURL else { return }

    do {
      if FileManager.default.fileExists(atPath: tempURL.path) {
        try FileManager.default.removeItem(at: tempURL)
        AppLogger.viewModel.info("Cleaned up temporary ebook file")
      }
    } catch {
      AppLogger.viewModel.error("Failed to cleanup temporary file: \(error)")
    }

    temporaryFileURL = nil
  }
}

extension EbookReaderViewModel: EPUBNavigatorDelegate, PDFNavigatorDelegate {
  func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
    updateProgress()
    updateCurrentChapterIndex()
    syncProgressToServer(progress)
    if let vc = navigator as? UIViewController {
      updateCurrentScrollView(in: vc.view)
    }
    (chapterProgress as? ChapterProgressViewModel)?.onLocationChanged()
    mediaOverlayLocationChanged()
  }

  func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
    AppLogger.viewModel.error("Navigator error: \(error)")
  }

  func navigator(
    _ navigator: EPUBNavigatorViewController,
    setupUserScripts userContentController: WKUserContentController
  ) {
    let source = #"""
      const style = document.createElement("style");
      style.textContent = `
        :root[style*="readium-night-on"] [*|type~="titlepage"] img:only-child,
        :root[style*="readium-night-on"] [epub\\:type~="titlepage"] img:only-child {
          filter: none !important;
          background-color: white !important;
        }
      `;
      document.documentElement.append(style);
      """#
    userContentController.addUserScript(
      WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    )
  }

  func navigatorContentInset(_ navigator: VisualNavigator) -> UIEdgeInsets? {
    guard let viewController = navigator as? UIViewController else { return nil }

    let isMiniPlayerVisible = viewController.additionalSafeAreaInsets.bottom > 0
    guard chapterProgress != nil || isMiniPlayerVisible else { return nil }

    let windowInsets = viewController.view.window?.safeAreaInsets ?? .zero
    var insets: UIEdgeInsets
    if chapterProgress != nil {
      let headerHeight = viewController.additionalSafeAreaInsets.top
      let top = headerHeight > 0 ? windowInsets.top + headerHeight : max(windowInsets.top, 40)
      insets = UIEdgeInsets(top: top, left: 0, bottom: windowInsets.bottom, right: 0)
    } else {
      insets = UIDevice.current.userInterfaceIdiom == .phone ? windowInsets : .zero
    }
    if isMiniPlayerVisible {
      insets.bottom = EbookReaderView.miniPlayerInset(safeAreaBottom: windowInsets.bottom)
    }
    return insets
  }
}

extension EPUBNavigatorViewController {
  @objc func playFromHere(_ sender: Any?) {
    (delegate as? EbookReaderViewModel)?.playFromHere()
  }
}

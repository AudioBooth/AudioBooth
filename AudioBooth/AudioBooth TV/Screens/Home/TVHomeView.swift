import API
import Combine
import NukeUI
import SwiftUI

struct TVHomeView: View {
  @ObservedObject var model: Model
  @State private var belowFold = false
  private let showcaseHeight: CGFloat = 800

  var body: some View {
    Group {
      if model.isLoading && model.sections.isEmpty {
        ProgressView("Loading...")
      } else if model.sections.isEmpty {
        ContentUnavailableView(
          "No Content",
          systemImage: "book.closed",
          description: Text("Nothing to show yet.")
        )
      } else {
        content
      }
    }
    .onAppear(perform: model.onAppear)
  }

  var content: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 40) {
        if let hero = model.heroItem {
          heroView(hero)
        }

        ForEach(model.sections) { section in
          sectionView(section)
        }
      }
      .scrollTargetLayout()
    }
    .background(alignment: .top) {
      if let hero = model.heroItem {
        heroBackground(coverURL: hero.coverURL)
      }
    }
    .scrollTargetBehavior(
      FoldSnappingScrollTargetBehavior(
        aboveFold: !belowFold,
        showcaseHeight: model.heroItem != nil ? showcaseHeight : 0
      )
    )
    .scrollClipDisabled()
  }

  func heroView(_ hero: HeroItem) -> some View {
    VStack(alignment: .leading) {
      Spacer()

      VStack(alignment: .leading, spacing: 8) {
        Text(hero.title)
          .font(.title)
          .fontWeight(.bold)

        if let author = hero.author {
          Text(author)
            .font(.title3)
            .foregroundStyle(.secondary)
        }
      }

      Spacer()
        .frame(height: 24)

      HStack(spacing: 20) {
        NavigationLink(value: hero.id) {
          Label("View Book", systemImage: "book")
        }

        Button(action: { model.onPlayHero() }) {
          Label("Play", systemImage: "play.fill")
        }
      }
      .padding(.bottom, 80)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 60)
    .focusSection()
    .containerRelativeFrame(.vertical, alignment: .topLeading) { length, _ in
      length * 0.8
    }
    .onScrollVisibilityChange { visible in
      withAnimation {
        belowFold = !visible
      }
    }
  }

  func heroBackground(coverURL: URL?) -> some View {
    LazyImage(url: coverURL) { state in
      if let image = state.image {
        image
          .resizable()
          .aspectRatio(contentMode: .fill)
      } else {
        Color.clear
      }
    }
    .overlay {
      LinearGradient(
        stops: [
          .init(color: .clear, location: 0),
          .init(color: .clear, location: 0.2),
          .init(color: .black.opacity(0.6), location: 0.25),
          .init(color: .black, location: 0.5),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    }
    .overlay {
      Rectangle()
        .fill(.regularMaterial)
        .mask {
          LinearGradient(
            stops: [
              .init(color: .black, location: 0.25),
              .init(color: .black.opacity(belowFold ? 1 : 0.3), location: 0.375),
              .init(color: .black.opacity(belowFold ? 1 : 0), location: 0.5),
            ],
            startPoint: .bottom,
            endPoint: .top
          )
        }
    }
    .ignoresSafeArea()
  }

  func sectionView(_ section: Section) -> some View {
    VStack(alignment: .leading, spacing: 24) {
      Text(section.title)
        .font(.title3)
        .fontWeight(.semibold)
        .padding(.horizontal, 60)

      ScrollView(.horizontal) {
        LazyHStack(spacing: 40) {
          ForEach(section.items) { item in
            if let series = item.seriesDestination {
              NavigationLink(value: series) {
                TVCover(url: item.coverURL, progress: item.progress, sequence: item.sequence)
                  .hoverEffect(.highlight)
                  .frame(width: 240, height: 240)

                TVCardLabel(title: item.title, subtitle: item.subtitle, width: 240)
              }
            } else if let author = item.authorDestination {
              NavigationLink(value: author) {
                TVCover(url: item.coverURL, progress: item.progress, sequence: item.sequence)
                  .hoverEffect(.highlight)
                  .frame(width: 240, height: 240)

                TVCardLabel(title: item.title, subtitle: item.subtitle, width: 240)
              }
            } else {
              NavigationLink(value: item.id) {
                TVCover(url: item.coverURL, progress: item.progress, sequence: item.sequence)
                  .hoverEffect(.highlight)
                  .frame(width: 240, height: 240)

                TVCardLabel(title: item.title, subtitle: item.subtitle, width: 240)
              }
            }
          }
        }
        .padding(.horizontal, 60)
      }
      .scrollClipDisabled()
      .buttonStyle(.borderless)
      .focusSection()
    }
  }
}

extension TVHomeView {
  struct HeroItem {
    let id: String
    let title: String
    let author: String?
    let coverURL: URL?
  }

  struct SeriesDestination: Hashable {
    let id: String
    let name: String
  }

  struct AuthorDestination: Hashable {
    let id: String
    let name: String
  }

  struct SectionItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let coverURL: URL?
    let progress: Double?
    let sequence: String?
    let seriesDestination: SeriesDestination?
    let authorDestination: AuthorDestination?
  }

  struct Section: Identifiable {
    let id: String
    let title: String
    let items: [SectionItem]
  }

  @Observable
  class Model: ObservableObject {
    var heroItem: HeroItem?
    var sections: [Section]
    var isLoading: Bool

    func onAppear() {}
    func refresh() {}
    func onPlayHero() {}

    init(
      heroItem: HeroItem? = nil,
      sections: [Section] = [],
      isLoading: Bool = false
    ) {
      self.heroItem = heroItem
      self.sections = sections
      self.isLoading = isLoading
    }
  }
}

struct FoldSnappingScrollTargetBehavior: ScrollTargetBehavior {
  var aboveFold: Bool
  var showcaseHeight: CGFloat

  func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
    guard showcaseHeight > 0 else { return }

    if aboveFold && target.rect.minY < showcaseHeight * 0.3 {
      return
    }

    if !aboveFold && target.rect.minY > showcaseHeight {
      return
    }

    let showcaseRevealThreshold = showcaseHeight * 0.7
    let snapToHideRange = showcaseRevealThreshold...showcaseHeight

    if aboveFold || snapToHideRange.contains(target.rect.origin.y) {
      target.rect.origin.y = showcaseHeight
    } else {
      target.rect.origin.y = 0
    }
  }
}

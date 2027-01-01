import API
import SwiftUI

/// The "Match" tab: searches a metadata provider and applies the chosen fields of a result.
struct BookEditMatchTab: View {
  @ObservedObject var model: BookEditView.Model

  @State private var selectedMatch: BookMatch?

  var body: some View {
    List {
      Section {
        Picker("Provider", selection: $model.matchProvider) {
          ForEach(model.matchProviders) { provider in
            Text(provider.text).tag(provider.value)
          }
        }
        TextField("Title", text: $model.matchTitle)
          .onSubmit { model.onSearchMatches() }
        TextField("Author", text: $model.matchAuthor)
          .onSubmit { model.onSearchMatches() }
        Button {
          model.onSearchMatches()
        } label: {
          Label("Search", systemImage: "magnifyingglass")
        }
        .disabled(model.isSearchingMatches || model.matchTitle.trimmingCharacters(in: .whitespaces).isEmpty)
      }

      Section {
        if model.isSearchingMatches {
          ProgressView()
            .frame(maxWidth: .infinity)
        } else if let error = model.matchSearchError {
          Text(error)
            .foregroundStyle(.secondary)
        } else {
          ForEach(model.matchResults) { match in
            Button {
              selectedMatch = match
            } label: {
              BookMatchRow(match: match)
            }
            .tint(.primary)
          }
        }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .navigationDestination(item: $selectedMatch) { match in
      BookMatchDetailView(model: model, match: match) {
        selectedMatch = nil
      }
    }
  }
}

extension BookMatch: @retroactive Hashable {
  public static func == (lhs: BookMatch, rhs: BookMatch) -> Bool { lhs.id == rhs.id }
  public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct BookMatchRow: View {
  let match: BookMatch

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
        if let subtitle = match.subtitle {
          Text(subtitle)
            .font(.subheadline)
        }
        if !match.authors.isEmpty {
          Text(match.authors.joined(separator: ", "))
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        if let series = match.series.first {
          Text(series.sequence.map { "\(series.name) #\($0)" } ?? series.name)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if let year = match.publishedYear {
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

/// Shows every field the result provides next to the current value, with a toggle to apply it.
private struct BookMatchDetailView: View {
  @ObservedObject var model: BookEditView.Model
  let match: BookMatch
  let onApplied: () -> Void

  @State private var selectedFields: Set<BookEditView.MatchField> = []

  private var availableFields: [BookEditView.MatchField] {
    BookEditView.MatchField.allCases.filter { newValue(for: $0) != nil }
  }

  var body: some View {
    List {
      Section {
        Button(selectedFields.count == availableFields.count ? "Deselect All" : "Select All") {
          if selectedFields.count == availableFields.count {
            selectedFields.removeAll()
          } else {
            selectedFields = Set(availableFields)
          }
        }
      }

      ForEach(availableFields, id: \.self) { field in
        Section {
          Toggle(isOn: binding(for: field)) {
            Text(field.title)
              .font(.headline)
          }

          if field == .cover {
            LazyImage(url: match.coverURL) { state in
              if let image = state.image {
                image.resizable().scaledToFit()
              } else {
                ProgressView()
              }
            }
            .frame(maxHeight: 160)
            .frame(maxWidth: .infinity)
          } else if let value = newValue(for: field) {
            Text(displayText(value, for: field))
              .lineLimit(field == .description ? 8 : nil)
          }

          if field != .cover, let current = currentValue(for: field), !current.isEmpty {
            LabeledContent("Current") {
              Text(displayText(current, for: field))
                .lineLimit(field == .description ? 3 : nil)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
          }
        }
      }
    }
    .navigationTitle(match.title ?? String(localized: "Match"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Apply") {
          model.onApplyMatch(match, fields: selectedFields)
          onApplied()
        }
        .disabled(selectedFields.isEmpty || model.isBusy)
      }
    }
    .onAppear {
      selectedFields = Set(availableFields)
    }
  }

  /// Descriptions are stored as HTML (the server and web client keep the markup), so only the preview
  /// is shown as plain text; the value applied is the original HTML.
  private func displayText(_ value: String, for field: BookEditView.MatchField) -> String {
    field == .description ? value.htmlStripped : value
  }

  private func binding(for field: BookEditView.MatchField) -> Binding<Bool> {
    Binding(
      get: { selectedFields.contains(field) },
      set: { isOn in
        if isOn {
          selectedFields.insert(field)
        } else {
          selectedFields.remove(field)
        }
      }
    )
  }

  private func newValue(for field: BookEditView.MatchField) -> String? {
    let value: String?
    switch field {
    case .cover: value = match.coverURL?.absoluteString
    case .title: value = match.title
    case .subtitle: value = match.subtitle
    case .authors: value = match.authors.joined(separator: ", ")
    case .narrators: value = match.narrators.joined(separator: ", ")
    case .series: value = Self.seriesText(match.series.map { (name: $0.name, sequence: $0.sequence ?? "") })
    case .description: value = match.description
    case .publisher: value = match.publisher
    case .publishedYear: value = match.publishedYear
    case .genres: value = match.genres.joined(separator: ", ")
    case .tags: value = match.tags.joined(separator: ", ")
    case .language: value = match.language
    case .isbn: value = match.isbn
    case .asin: value = match.asin
    case .explicit: value = match.explicit.map { $0 ? String(localized: "Yes") : String(localized: "No") }
    case .abridged: value = match.abridged.map { $0 ? String(localized: "Yes") : String(localized: "No") }
    }
    guard let value, !value.isEmpty else { return nil }
    return value
  }

  private func currentValue(for field: BookEditView.MatchField) -> String? {
    let form = model.originalForm
    switch field {
    case .cover: return nil
    case .title: return form.title
    case .subtitle: return form.subtitle
    case .authors: return form.authors.map(\.name).joined(separator: ", ")
    case .narrators: return form.narrators.map(\.name).joined(separator: ", ")
    case .series: return Self.seriesText(form.series.map { (name: $0.name, sequence: $0.sequence) })
    case .description: return form.description
    case .publisher: return form.publisher
    case .publishedYear: return form.publishedYear
    case .genres: return form.genres.map(\.name).joined(separator: ", ")
    case .tags: return form.tags.map(\.name).joined(separator: ", ")
    case .language: return form.language
    case .isbn: return form.isbn
    case .asin: return form.asin
    case .explicit: return form.explicit ? String(localized: "Yes") : String(localized: "No")
    case .abridged: return form.abridged ? String(localized: "Yes") : String(localized: "No")
    }
  }

  private static func seriesText(_ series: [(name: String, sequence: String)]) -> String {
    series
      .map { $0.sequence.isEmpty ? $0.name : "\($0.name) #\($0.sequence)" }
      .joined(separator: ", ")
  }
}

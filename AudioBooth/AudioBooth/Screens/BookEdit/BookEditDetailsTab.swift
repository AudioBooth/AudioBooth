import SwiftUI

/// The "Details" tab: edits the book's metadata fields and tags.
struct BookEditDetailsTab: View {
  @ObservedObject var model: BookEditView.Model

  var body: some View {
    Form {
      Section {
        TextField("Title", text: $model.form.title)
        TextField("Subtitle", text: $model.form.subtitle)
      }

      EntryListSection(
        title: "Authors",
        addTitle: "Add Author",
        placeholder: "Author",
        entries: $model.form.authors
      )

      seriesSection

      EntryListSection(
        title: "Narrators",
        addTitle: "Add Narrator",
        placeholder: "Narrator",
        entries: $model.form.narrators
      )

      Section("Description") {
        TextField("Description", text: $model.form.description, axis: .vertical)
          .lineLimit(4...12)
      }

      EntryListSection(
        title: "Genres",
        addTitle: "Add Genre",
        placeholder: "Genre",
        entries: $model.form.genres
      )

      EntryListSection(
        title: "Tags",
        addTitle: "Add Tag",
        placeholder: "Tag",
        entries: $model.form.tags
      )

      Section {
        LabeledTextField(title: "Publish Year", text: $model.form.publishedYear)
          .keyboardType(.numberPad)
        LabeledTextField(title: "Publisher", text: $model.form.publisher)
        LabeledTextField(title: "Language", text: $model.form.language)
        LabeledTextField(title: "ISBN", text: $model.form.isbn)
        LabeledTextField(title: "ASIN", text: $model.form.asin)
      }

      Section {
        Toggle("Explicit", isOn: $model.form.explicit)
        Toggle("Abridged", isOn: $model.form.abridged)
      }
    }
    .scrollDismissesKeyboard(.interactively)
  }

  private var seriesSection: some View {
    Section("Series") {
      ForEach($model.form.series) { $entry in
        HStack {
          TextField("Series", text: $entry.name)
          Divider()
          TextField("#", text: $entry.sequence)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 60)
        }
      }
      .onDelete { model.form.series.remove(atOffsets: $0) }

      Button {
        model.form.series.append(.init(name: ""))
      } label: {
        Label("Add Series", systemImage: "plus")
      }
    }
  }
}

/// A form section with one editable text field per entry, swipe to delete and an add button.
private struct EntryListSection: View {
  let title: LocalizedStringKey
  let addTitle: LocalizedStringKey
  let placeholder: LocalizedStringKey
  @Binding var entries: [BookEditView.Entry]

  var body: some View {
    Section(title) {
      ForEach($entries) { $entry in
        TextField(placeholder, text: $entry.name)
      }
      .onDelete { entries.remove(atOffsets: $0) }

      Button {
        entries.append(.init(name: ""))
      } label: {
        Label(addTitle, systemImage: "plus")
      }
    }
  }
}

private struct LabeledTextField: View {
  let title: LocalizedStringKey
  @Binding var text: String

  var body: some View {
    LabeledContent(title) {
      TextField(title, text: $text)
        .multilineTextAlignment(.trailing)
    }
  }
}

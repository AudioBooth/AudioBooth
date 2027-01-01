import API
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The "Cover" tab: upload, pick from the item folder, search providers, or remove the cover.
struct BookEditCoverTab: View {
  @ObservedObject var model: BookEditView.Model

  @State private var photoItem: PhotosPickerItem?
  @State private var isFileImporterPresented = false
  @State private var isURLPromptPresented = false
  @State private var urlText = ""
  @State private var isRemoveConfirmationPresented = false

  private let gridColumns = [GridItem(.adaptive(minimum: 90), spacing: 12)]

  var body: some View {
    Form {
      currentCoverSection

      if !model.localImages.isEmpty {
        localImagesSection
      }

      searchSection
    }
    .scrollDismissesKeyboard(.interactively)
    .onChange(of: photoItem) { _, item in
      guard let item else { return }
      photoItem = nil
      Task {
        if let data = try? await item.loadTransferable(type: Data.self) {
          model.onUploadCover(data)
        } else {
          model.errorMessage = String(localized: "Unable to read the selected image.")
        }
      }
    }
    .fileImporter(isPresented: $isFileImporterPresented, allowedContentTypes: [.image]) { result in
      switch result {
      case .success(let url):
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) {
          model.onUploadCover(data)
        } else {
          model.errorMessage = String(localized: "Unable to read the selected image.")
        }
      case .failure(let error):
        model.errorMessage = error.localizedDescription
      }
    }
    .alert("Cover from URL", isPresented: $isURLPromptPresented) {
      TextField("https://", text: $urlText)
        .keyboardType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      Button("Cancel", role: .cancel) {}
      Button("Apply") { model.onSetCoverFromURL(urlText) }
    } message: {
      Text("The server will download the image and use it as the cover.")
    }
    .confirmationDialog(
      "Remove Cover",
      isPresented: $isRemoveConfirmationPresented,
      titleVisibility: .visible
    ) {
      Button("Remove Cover", role: .destructive) { model.onRemoveCover() }
    } message: {
      Text("The book will be shown without a cover.")
    }
  }

  private var currentCoverSection: some View {
    Section {
      HStack {
        Spacer()
        LazyImage(url: model.coverURL) { state in
          if let image = state.image {
            image.resizable().scaledToFit()
          } else {
            RoundedRectangle(cornerRadius: 8)
              .fill(.secondary.opacity(0.2))
              .overlay {
                Image(systemName: "photo")
                  .font(.largeTitle)
                  .foregroundStyle(.secondary)
              }
              .aspectRatio(1, contentMode: .fit)
          }
        }
        .frame(maxHeight: 220)
        .clipShape(.rect(cornerRadius: 8))
        Spacer()
      }
      .listRowBackground(Color.clear)

      PhotosPicker(selection: $photoItem, matching: .images) {
        Label("Upload from Photos", systemImage: "photo.on.rectangle")
      }

      Button {
        isFileImporterPresented = true
      } label: {
        Label("Upload from Files", systemImage: "folder")
      }

      Button {
        urlText = ""
        isURLPromptPresented = true
      } label: {
        Label("Use Image URL", systemImage: "link")
      }

      Button(role: .destructive) {
        isRemoveConfirmationPresented = true
      } label: {
        Label("Remove Cover", systemImage: "trash")
      }
      .foregroundStyle(.red)
    }
  }

  private var localImagesSection: some View {
    Section("Images in Book Folder") {
      LazyVGrid(columns: gridColumns, spacing: 12) {
        ForEach(model.localImages) { image in
          Button {
            model.onSelectLocalImage(image)
          } label: {
            LocalImageThumbnail(image: image, model: model)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.vertical, 4)
    }
  }

  private var searchSection: some View {
    Section {
      Picker("Provider", selection: $model.coverProvider) {
        ForEach(model.coverProviders) { provider in
          Text(provider.text).tag(provider.value)
        }
      }
      TextField("Title", text: $model.coverSearchTitle)
        .onSubmit { model.onSearchCovers() }
      TextField("Author", text: $model.coverSearchAuthor)
        .onSubmit { model.onSearchCovers() }
      Button {
        model.onSearchCovers()
      } label: {
        Label("Search", systemImage: "magnifyingglass")
      }
      .disabled(model.isSearchingCovers || model.coverSearchTitle.trimmingCharacters(in: .whitespaces).isEmpty)

      if model.isSearchingCovers {
        ProgressView()
          .frame(maxWidth: .infinity)
      } else if let error = model.coverSearchError {
        Text(error)
          .foregroundStyle(.secondary)
      } else if !model.coverResults.isEmpty {
        LazyVGrid(columns: gridColumns, spacing: 12) {
          ForEach(model.coverResults, id: \.self) { url in
            Button {
              model.onSelectCover(url)
            } label: {
              CoverThumbnail(url: url)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 4)
      }
    } header: {
      Text("Search for Cover")
    } footer: {
      if !model.coverResults.isEmpty {
        Text("Tap a cover to use it.")
      }
    }
  }
}

private struct CoverThumbnail: View {
  let url: URL

  var body: some View {
    LazyImage(url: url) { state in
      if let image = state.image {
        image.resizable().scaledToFit()
      } else if state.error != nil {
        Image(systemName: "exclamationmark.triangle")
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 90)
      } else {
        ProgressView()
          .frame(maxWidth: .infinity, minHeight: 90)
      }
    }
    .frame(maxWidth: .infinity)
    .clipShape(.rect(cornerRadius: 6))
  }
}

/// Library files need an authenticated request, so they are loaded through the API instead of `LazyImage`.
private struct LocalImageThumbnail: View {
  let image: BookEditView.LocalImage
  let model: BookEditView.Model

  @State private var uiImage: UIImage?
  @State private var didFail = false

  var body: some View {
    VStack(spacing: 4) {
      Group {
        if let uiImage {
          Image(uiImage: uiImage).resizable().scaledToFit()
        } else if didFail {
          Image(systemName: "photo")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 90)
        } else {
          ProgressView()
            .frame(maxWidth: .infinity, minHeight: 90)
        }
      }
      .clipShape(.rect(cornerRadius: 6))

      Text(image.filename)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .task(id: image.id) {
      uiImage = await model.loadLocalImage(image)
      didFail = uiImage == nil
    }
  }
}

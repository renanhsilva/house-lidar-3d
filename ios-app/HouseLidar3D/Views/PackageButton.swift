import SwiftUI

struct PackageButton: View {
    let folder: URL
    @State private var busy = false
    @State private var package: Package?
    @State private var errorMessage: String?

    private struct Package: Identifiable {
        let id: URL
    }

    var body: some View {
        Button {
            let input = folder
            busy = true
            Task {
                defer { busy = false }
                do {
                    let url = try await Task.detached(priority: .userInitiated) {
                        try ScanPackage.build(folder: input)
                    }.value
                    package = Package(id: url)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        } label: {
            if busy {
                HStack { ProgressView(); Text("Preparando ZIP…") }
            } else {
                Label("Exportar planta completa para IA (.zip)", systemImage: "archivebox")
            }
        }
        .disabled(busy)
        .sheet(item: $package) { item in
            PackageShareSheet(url: item.id)
                .onDisappear { try? FileManager.default.removeItem(at: item.id) }
        }
        .alert("Falha ao criar o ZIP", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

private struct PackageShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct PhotoThumbnail: View {
    let url: URL
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(spacing: 4) {
            Color.secondary.opacity(0.12)
                .frame(height: 100)
                .overlay {
                    if let thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.caption2.monospacedDigit())
        }
        .task(id: url) {
            let file = url
            let image = await Task.detached { PhotoMap.thumbnail(file, size: 300) }.value
            if !Task.isCancelled { thumbnail = image }
        }
        .onDisappear { thumbnail = nil }
    }
}

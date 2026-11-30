import SwiftUI
import UIKit

struct ContentView: View {
    private enum Phase {
        case start
        case loading
        case ready([UIImage])
        case empty
        case failed(String)
    }

    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var phase: Phase = .start
    @State private var page = 0
    private let loader = HealthLoader()

    private var years: [Int] {
        let now = Calendar.current.component(.year, from: .now)
        return [now, now - 1, now - 2]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                switch phase {
                case .start: intro
                case .loading: ProgressView("Reading your workouts…").frame(maxHeight: .infinity)
                case .ready(let images): cards(images)
                case .empty: message("No workouts found for \(String(year)).",
                                     "If you've logged workouts, allow access in Settings → Health → Data Access & Devices → Year Recap.")
                case .failed(let why): message("Something went wrong.", why)
                }
            }
            .padding()
            .navigationTitle("Year Recap")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Picker("Year", selection: $year) {
                        ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .onChange(of: year) { _, _ in if case .start = phase {} else { load() } }
                }
            }
        }
    }

    private var intro: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "figure.run.circle.fill").font(.system(size: 80)).foregroundStyle(.tint)
            Text("Your year in sport, free").font(.title.bold())
            Text("Year Recap turns the workouts in Apple Health into five shareable cards: totals, top activities, your longest session, your rhythm and your best streak.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Text("Read-only. Your health data never leaves your iPhone.")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button { load() } label: {
                Text("Make my \(String(year)) recap").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func cards(_ images: [UIImage]) -> some View {
        VStack(spacing: 12) {
            TabView(selection: $page) {
                ForEach(images.indices, id: \.self) { i in
                    Image(uiImage: images[i]).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 16)).shadow(radius: 6).padding(.horizontal, 8).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            if images.indices.contains(page) {
                let image = Image(uiImage: images[page])
                ShareLink(item: image, preview: SharePreview("My \(String(year)) in sport", image: image)) {
                    Label("Share this card", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text(title).font(.title3.bold())
            Text(detail).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Try again") { load() }.buttonStyle(.bordered)
            Spacer()
        }
    }

    private func load() {
        phase = .loading
        page = 0
        let y = year
        Task {
            do {
                let workouts = try await loader.workouts(in: y)
                if workouts.isEmpty { phase = .empty; return }
                phase = .ready(Cards.render(Recap.make(year: y, workouts: workouts)))
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

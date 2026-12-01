import SwiftUI
import UIKit

struct ContentView: View {
    private enum Phase {
        case start
        case loading
        case ready
        case empty
        case failed(String)
    }

    @StateObject private var store = Store()
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var phase: Phase = .start
    @State private var recap: Recap?
    @State private var images: [UIImage] = []       // the five free cards
    @State private var proImages: [UIImage] = []    // heatmap and collage
    @State private var theme = 0
    @State private var page = 0
    @State private var showUnlock = false
    @State private var videoURL: URL?
    @State private var videoProgress: Double?
    @State private var videoTask: Task<Void, Never>?
    private let loader = HealthLoader()

    private var thisYear: Int { Calendar.current.component(.year, from: .now) }
    private var years: [Int] { [thisYear, thisYear - 1, thisYear - 2] }
    /// Pro extras are shown (locked or unlocked) only when Pro is owned or can be bought.
    private var proVisible: Bool { store.isPro || store.product != nil }
    private var pageCount: Int { images.count + (proVisible ? proImages.count : 0) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                switch phase {
                case .start: intro
                case .loading: ProgressView("Reading your workouts…").frame(maxHeight: .infinity)
                case .ready: cards
                case .empty: message("No workouts found for \(String(year)).",
                                     "If you've logged workouts, allow access in Settings → Health → Data Access & Devices → Year Recap.")
                case .failed(let why): message("Something went wrong.", why)
                }
            }
            .padding()
            .navigationTitle("Year Recap")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { yearMenu }
            }
            .sheet(isPresented: $showUnlock) { unlockSheet }
            .alert("Year Recap", isPresented: Binding(get: { store.message != nil && !showUnlock }, set: { if !$0 { store.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.message ?? "") }
        }
    }

    // Past years are part of Pro. If Pro can't be bought yet (product not set up), only this year is offered.
    private var yearMenu: some View {
        Menu {
            ForEach(years, id: \.self) { y in
                let locked = y != thisYear && !store.isPro
                if !locked || store.product != nil {
                    Button { pick(y) } label: {
                        if locked {
                            Label(String(y), systemImage: "lock.fill")
                        } else if y == year {
                            Label(String(y), systemImage: "checkmark")
                        } else {
                            Text(String(y))
                        }
                    }
                }
            }
        } label: {
            Label(String(year), systemImage: "calendar")
        }
    }

    private func pick(_ y: Int) {
        if y != thisYear && !store.isPro { showUnlock = true; return }
        year = y
        if case .start = phase { return }
        load()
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
            Button("See a sample recap") { showSample() }.font(.subheadline)
        }
    }

    private func image(at index: Int) -> UIImage? {
        if images.indices.contains(index) { return images[index] }
        let pro = index - images.count
        return proImages.indices.contains(pro) ? proImages[pro] : nil
    }

    private func isLocked(_ index: Int) -> Bool { index >= images.count && !store.isPro }

    private var cards: some View {
        VStack(spacing: 12) {
            if recap?.isSample == true {
                HStack {
                    Text("Sample data. Make your own from Apple Health.").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Use my data") { load() }.font(.footnote.bold())
                }
            }

            TabView(selection: $page) {
                ForEach(0..<pageCount, id: \.self) { i in
                    cardPage(i).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .onChange(of: pageCount) { _, count in if page >= count { page = 0 } }

            if proVisible {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Cards.themes.indices, id: \.self) { i in
                            let locked = i > 0 && !store.isPro
                            Button {
                                if locked { showUnlock = true } else { theme = i; rerender() }
                            } label: {
                                Label(Cards.themes[i].name, systemImage: locked ? "lock.fill" : (i == theme ? "checkmark" : "paintpalette"))
                                    .font(.subheadline)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }

            if isLocked(page) {
                Button { showUnlock = true } label: {
                    Label("Unlock Year Recap Pro", systemImage: "lock.open").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            } else if let current = image(at: page) {
                let picture = Image(uiImage: current)
                ShareLink(item: picture, preview: SharePreview("My \(String(year)) in sport", image: picture)) {
                    Label("Share this card", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }

            if proVisible { videoRow }
        }
    }

    @ViewBuilder private func cardPage(_ index: Int) -> some View {
        if let picture = image(at: index) {
            if isLocked(index) {
                ZStack {
                    Image(uiImage: picture).resizable().scaledToFit().blur(radius: 14)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    VStack(spacing: 10) {
                        Image(systemName: "lock.fill").font(.largeTitle)
                        Text("In Year Recap Pro").font(.headline)
                        Button("Unlock") { showUnlock = true }.buttonStyle(.borderedProminent)
                    }
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
                .padding(.horizontal, 8)
            } else {
                Image(uiImage: picture).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16)).shadow(radius: 6).padding(.horizontal, 8)
            }
        }
    }

    @ViewBuilder private var videoRow: some View {
        if let progress = videoProgress {
            ProgressView(value: progress) { Text("Making your video…").font(.footnote) }
        } else if let url = videoURL {
            ShareLink(item: url, preview: SharePreview("My \(String(year)) in sport")) {
                Label("Share my video", systemImage: "play.rectangle.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        } else {
            Button { makeVideo() } label: {
                Label(store.isPro ? "Make my video" : "Make my video (Pro)", systemImage: store.isPro ? "film" : "lock.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
    }

    private var unlockSheet: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles").font(.system(size: 48)).foregroundStyle(.tint).padding(.top, 30)
            Text("Year Recap Pro").font(.title.bold())
            VStack(alignment: .leading, spacing: 10) {
                Label("An animated video of your year", systemImage: "film")
                Label("Year heatmap and whole-year collage", systemImage: "square.grid.3x3.fill")
                Label("Recaps for past years", systemImage: "calendar")
                Label("Four extra card themes", systemImage: "paintpalette")
                Label("One-time purchase, no subscription", systemImage: "checkmark.seal")
            }
            Spacer()
            if store.isPro {
                Text("Unlocked. Thank you!").font(.headline)
                Button("Done") { showUnlock = false }.buttonStyle(.borderedProminent)
            } else if let product = store.product {
                Button {
                    Task { await store.buy(); if store.isPro { showUnlock = false } }
                } label: {
                    Text("Unlock for \(product.displayPrice)").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("Pro isn't available right now. Please try again later.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button("Restore purchase") { Task { await store.restore() } }.font(.footnote)
        }
        .padding()
        .presentationDetents([.large])
        // Messages from buying or restoring must show on top of this sheet.
        .alert("Year Recap", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.message ?? "") }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text(title).font(.title3.bold())
            Text(detail).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Try again") { load() }.buttonStyle(.bordered)
            Button("See a sample recap") { showSample() }.font(.subheadline)
            Spacer()
        }
    }

    private func showSample() {
        page = 0
        recap = Recap.sample(year: year)
        rerender()
        phase = .ready
    }

    /// Draws every card again (after loading, or a theme change) and forgets any video made from the old ones.
    private func rerender() {
        guard let recap else { return }
        videoTask?.cancel()
        videoTask = nil
        videoURL = nil
        videoProgress = nil
        images = Cards.render(recap, theme: Cards.themes[theme])
        proImages = Cards.renderPro(recap, theme: Cards.themes[theme], free: images)
        if page >= pageCount { page = 0 }
    }

    private func makeVideo() {
        guard store.isPro else { showUnlock = true; return }
        guard let recap, videoProgress == nil else { return }
        let chosen = Cards.themes[theme]
        videoProgress = 0
        videoTask = Task {
            do {
                let url = try await VideoMaker.make(recap: recap, theme: chosen) { done in
                    if !Task.isCancelled { videoProgress = done }
                }
                if !Task.isCancelled { videoURL = url }
            } catch is CancellationError {
                // a newer render replaced this one
            } catch {
                if !Task.isCancelled { store.message = error.localizedDescription }
            }
            if !Task.isCancelled { videoProgress = nil }
        }
    }

    private func load() {
        phase = .loading
        page = 0
        let y = year
        Task {
            do {
                let workouts = try await loader.workouts(in: y)
                guard y == year else { return }   // the person picked another year while this one loaded
                if workouts.isEmpty { phase = .empty; return }
                recap = Recap.make(year: y, workouts: workouts)
                rerender()
                phase = .ready
            } catch {
                if y == year { phase = .failed(error.localizedDescription) }
            }
        }
    }
}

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
    @State private var images: [UIImage] = []
    @State private var theme = 0
    @State private var page = 0
    @State private var showUnlock = false
    private let loader = HealthLoader()

    private var thisYear: Int { Calendar.current.component(.year, from: .now) }
    private var years: [Int] { [thisYear, thisYear - 1, thisYear - 2] }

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
            .alert("Year Recap", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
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
                        Label(String(y), systemImage: locked ? "lock.fill" : (y == year ? "checkmark" : ""))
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
                ForEach(images.indices, id: \.self) { i in
                    Image(uiImage: images[i]).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 16)).shadow(radius: 6).padding(.horizontal, 8).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            if store.isPro || store.product != nil {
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

            if images.indices.contains(page) {
                let image = Image(uiImage: images[page])
                ShareLink(item: image, preview: SharePreview("My \(String(year)) in sport", image: image)) {
                    Label("Share this card", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var unlockSheet: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles").font(.system(size: 48)).foregroundStyle(.tint).padding(.top, 30)
            Text("Year Recap Pro").font(.title.bold())
            VStack(alignment: .leading, spacing: 10) {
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
        .presentationDetents([.medium])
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

    private func rerender() {
        guard let recap else { return }
        images = Cards.render(recap, theme: Cards.themes[theme])
    }

    private func load() {
        phase = .loading
        page = 0
        let y = year
        Task {
            do {
                let workouts = try await loader.workouts(in: y)
                if workouts.isEmpty { phase = .empty; return }
                recap = Recap.make(year: y, workouts: workouts)
                rerender()
                phase = .ready
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

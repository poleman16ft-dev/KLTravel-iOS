import SwiftUI
import PhotosUI
import KLTravelCore

// Port of DetailScreen.kt, ConfirmShotsCard.kt, LoungeCard.kt and ShareTripDialog.kt.

struct DetailView: View {
    @Environment(TravelModel.self) private var vm
    @Environment(PlannerModel.self) private var planner
    @Environment(\.dismiss) private var dismiss
    let item: TripItem
    @State private var skipping = false
    @State private var lounges: AirportLounges?
    @State private var loungeError: String?

    /// Built in steps: as one expression inside `body`, the Swift compiler can time out on it.
    private var whenText: String {
        var text: String = Fmt.dayHeading(item.date)
        if let start = item.start { text += " · " + Fmt.clock(start) }
        if let end = item.end { text += " – " + Fmt.clock(end) }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                RowPhotoView(item: item)
                Text(item.title).font(KL.font(22, .semibold)).strikethrough(item.skipped)
                Text(whenText)
                    .font(KL.font(15)).foregroundStyle(.secondary)
                if !item.location.isEmpty { Label(item.location, systemImage: "mappin").font(KL.font(15)) }
                if !item.address.isEmpty { Button { openURL(mapsURL(item.address)) } label: { Label(item.address, systemImage: "map") }.font(KL.font(14)) }
                info
                if item.needsTravel { routeCard }
                if item.isFlight { flightCard; loungeCard }
                Card { ShotsStrip(key: ConfirmShots.key(item)) }
                if item.kind == .EVENT {
                    Button(item.skipped ? "Undo \"Didn't do it\"" : "Didn't do it") {
                        skipping = true
                        Task { if let m = await vm.setSkipped(item, !item.skipped) { vm.syncMessage = m }; skipping = false }
                    }.buttonStyle(.bordered).disabled(skipping).accessibilityIdentifier("skip_button")
                    Button("Edit in the sheet") {
                        planner.startEdit(EditMatch.eventKey(item.date.description, item.start.map { Fmt.clock($0) } ?? "", item.title))
                        dismiss(); vm.openGroup = false
                    }.buttonStyle(.bordered)
                }
            }.padding(16)
        }
        .background(KL.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { vm.close() } } }
        .onAppear { vm.onDetailShown(item) }
    }

    @ViewBuilder var info: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                if !item.flight.isEmpty { Text("Flight \(item.flight)").font(KL.font(15, .medium)) }
                if !item.seat.isEmpty { Text("Seat \(item.seat)") }
                if !item.cabin.isEmpty { Text("Cabin \(item.cabin)") }
                if !item.aircraft.isEmpty { Text("Aircraft \(item.aircraft)") }
                if !item.confirmation.isEmpty { Text("Confirmation \(item.confirmation)").textSelection(.enabled) }
                if !item.phone.isEmpty { Button("Call \(item.phone)") { openURL("tel:" + item.phone.filter { "+0123456789".contains($0) }) } }
                if let c = item.cost, c > 0 { Text("Cost " + vm.costText(c, item.currency, item.paid) + (item.paid.isEmpty ? "" : " · paid \(item.paid)")) }
                if !item.transport.isEmpty { Text("Getting there: \(item.transport)") }
                if !item.notes.isEmpty { Text(item.notes).foregroundStyle(.secondary) }
            }.font(KL.font(14))
        }
    }

    @ViewBuilder var routeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Mode", selection: Binding(get: { vm.mode }, set: { vm.setMode(item, $0) })) {
                    ForEach(TravelMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Start from my location", isOn: Binding(get: { vm.useMyLocation }, set: { vm.setUseMyLocation(item, $0) })).font(KL.font(14))
                let r = vm.routeState
                if r.loading { ProgressView() }
                if let e = r.error { Text(e).font(KL.font(13)).foregroundStyle(KL.warn) }
                if let route = r.route {
                    Text("\(Layovers.durationText(Int(route.durationSec / 60))) · \(String(format: "%.1f", Double(route.distanceMeters) / 1609.34)) mi" + (route.trafficDelayMin > 0 ? " · +\(route.trafficDelayMin) min traffic" : ""))
                        .font(KL.font(16, .semibold))
                    if let o = r.originLabel { Text("From \(o)").font(KL.font(13)).foregroundStyle(.secondary) }
                    if let leave = r.leaveBy { Text("Leave by \(Fmt.clock(leave))").font(KL.font(15, .medium)).foregroundStyle(KL.secondary) }
                }
                Button("Directions") { openURL(directionsURL(item.address, mode: vm.mode)) }.buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder var flightCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Flight status").font(KL.font(15, .semibold)); Spacer()
                    if vm.flight.loading { ProgressView() } else { Button("Check now") { Task { await vm.refreshFlight(item) } } }
                }
                if let t = vm.flight.text { Text(t).font(KL.font(14)) } else { Text(vm.prefs.flightKey.isEmpty ? "Add a flight key in Settings for live gate and delay updates." : "Not checked yet.").font(KL.font(13)).foregroundStyle(.secondary) }
                if let e = vm.flight.error { Text(e).font(KL.font(13)).foregroundStyle(KL.warn) }
                HStack {
                    let airline = Airlines.forFlight(item.flight)
                    Button("Seats with \(airline.name)") { openURL(airline.url) }.buttonStyle(.bordered)
                    Button("Seat map") { openURL(Airlines.seatMapsUrl(item.flight, item.aircraft.isEmpty ? (FlightUpdater.plane(vm.prefs, item.id) ?? "") : item.aircraft)) }.buttonStyle(.bordered)
                }.font(KL.font(13))
            }
        }
    }

    @ViewBuilder var loungeCard: some View {
        let code = LoungeClient.airportCodes(item.location, item.title).first
        if let code {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Lounges at \(code)").font(KL.font(15, .semibold))
                    // 5.17.1: free, no key; the only lounge list with a Geoapify key.
                    Button("Search lounges in Google Maps") { openURL(LoungeClient.mapsSearchUrl(code)) }.buttonStyle(.bordered)
                    let mine = LoungeProgram.effective(vm.prefs.loungePrograms, item.cabin)
                    if let l = lounges {
                        if l.lounges.isEmpty { Text("No lounges found near the airport.").font(KL.font(13)).foregroundStyle(.secondary) }
                        ForEach(l.lounges, id: \.id) { lg in
                            let ok = LoungeProgram.matches(lg.name, mine, flightAlliance: Airlines.allianceOf(item.flight), statusAlliance: vm.prefs.statusAlliance)
                            VStack(alignment: .leading) {
                                Text(lg.name).font(KL.font(14, .medium))
                                Text(ok.isEmpty ? "Not covered by your memberships" : "You can get in: " + ok.map { $0.label }.joined(separator: ", ")).font(KL.font(12)).foregroundStyle(ok.isEmpty ? Color.secondary : KL.tertiary)
                            }.onTapGesture { if let u = lg.mapsUri { openURL(u) } }
                        }
                    } else if let e = loungeError { Text(e).font(KL.font(13)).foregroundStyle(KL.warn) }
                    else { ProgressView() }
                }
            }.task(id: code) {
                do { lounges = try await LoungeClient.load(vm.env, code, addressHint: item.address) } catch { loungeError = error.localizedDescription }
            }
        }
    }
}

/// Booking-confirmation screenshots for a row (5.5.0): kept on this phone only.
struct ShotsStrip: View {
    @Environment(TravelModel.self) private var vm
    let key: String
    @State private var picks: [PhotosPickerItem] = []
    @State private var viewing: URL?
    var body: some View {
        let shots = vm.shotsFor(key)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Confirmation screenshots").font(KL.font(14, .semibold)); Spacer()
                PhotosPicker(selection: $picks, maxSelectionCount: ConfirmShots.MAX_PER_ITEM, matching: .images) { Label("Add", systemImage: "plus") }
            }
            if shots.isEmpty { Text("Add a screenshot of the booking, boarding pass or QR code. It stays on this phone.").font(KL.font(12)).foregroundStyle(.secondary) }
            ScrollView(.horizontal) {
                HStack {
                    ForEach(shots, id: \.self) { f in
                        if let img = UIImage(contentsOfFile: f.path) {
                            Image(uiImage: img).resizable().scaledToFill().frame(width: 90, height: 120).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
                                .onTapGesture { viewing = f }
                                .contextMenu { Button("Delete", role: .destructive) { vm.deleteShot(f) } }
                        }
                    }
                }
            }
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var jpegs: [Data] = []
                for i in items { if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d) { jpegs.append(scaled(img).jpegData(compressionQuality: 0.92) ?? Data()) } }
                vm.addShots(key, jpegs: jpegs); picks = []
            }
        }
        .sheet(item: Binding(get: { viewing.map { IdBox(id: $0.path) } }, set: { if $0 == nil { viewing = nil } })) { b in
            if let img = UIImage(contentsOfFile: b.id) { ZoomImage(image: img) }
        }
    }
    func scaled(_ img: UIImage) -> UIImage {
        let long = max(img.size.width, img.size.height), maxPx = CGFloat(ConfirmShots.MAX_PX)
        let s = long > maxPx ? maxPx / long : 1
        let size = CGSize(width: img.size.width * s, height: img.size.height * s)
        return UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

struct ZoomImage: View {
    let image: UIImage
    @State private var scale: CGFloat = 1
    var body: some View {
        Image(uiImage: image).resizable().scaledToFit().scaleEffect(scale)
            .gesture(MagnificationGesture().onChanged { scale = max(1, $0) })
            .background(Color.black.ignoresSafeArea())
    }
}

// MARK: Share

struct ShareTripView: View {
    @Environment(TravelModel.self) private var vm
    @State private var name = ""
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Your name (shown to them)", text: $name) }
                Section(vm.shareWeb ? "Web link for \(vm.activeTrip?.name ?? "")" : "Share \(vm.activeTrip?.name ?? "")") {
                    switch vm.shareState {
                    case nil: ProgressView()
                    case .PUBLIC?: Text("Your sheet is shared by link, so their copy keeps updating.")
                    case .NOT_PUBLIC?:
                        Text("Your sheet isn't shared by link, so the web page can't show it yet.").foregroundStyle(KL.warn)
                        if vm.shareSignedIn { Button(vm.shareFixing ? "Changing…" : "Make it viewable by link") { Task { await vm.makeViewableByLink() } }.disabled(vm.shareFixing) }
                        Text("In Google Sheets: Share > General access > Anyone with the link > Viewer.").font(KL.font(13)).foregroundStyle(.secondary)
                    case .UNKNOWN?: Text("Couldn't check the sheet's sharing right now (offline?).").foregroundStyle(.secondary)
                    case .NO_SHEET?: Text("This trip has no sheet link, so the copy won't update.").foregroundStyle(.secondary)
                    }
                    if let e = vm.shareError { Text(e).foregroundStyle(KL.warn) }
                }
                if vm.shareWeb {
                    Section {
                        Text("• Costs are never shown on the web page.").font(KL.font(13))
                        if let link = vm.webLink(from: name) {
                            ShareLink(vm.shareState == .UNKNOWN ? "Share anyway" : "Share web link", item: WebLink.message(link, vm.activeTrip?.name ?? "", from: name))
                                .disabled(vm.shareState == .NOT_PUBLIC || vm.shareState == nil).accessibilityIdentifier("share_send")
                        }
                    }
                } else {
                    Section {
                        ShareLink("Send the trip", item: tripFile(), message: Text(appMessage()))
                            .accessibilityIdentifier("share_send")
                    }
                }
            }
            .navigationTitle("Share").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { vm.shareDialog = false } } }
            .onAppear { name = vm.prefs.shareName }
            .onChange(of: name) { _, n in vm.prefs.shareName = n }
        }
    }
    func tripFile() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(TripShare.fileName(vm.activeTrip?.name ?? "Trip"))
        try? vm.sharedTripText(from: name).write(to: u, atomically: true, encoding: .utf8)
        return u
    }
    func appMessage() -> String {
        "Open this in KL Travel to get the whole trip." + (vm.webLink(from: name).map { "\nNo KL Travel? See it in any browser: \($0)" } ?? "")
    }
}

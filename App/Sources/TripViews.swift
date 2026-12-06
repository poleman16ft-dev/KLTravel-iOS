import SwiftUI
import KLTravelCore

// The main tabs: Timeline, Transportation, Activities, Lodging and More (ports of TimelineScreen, CategoryScreen,
// HotelsScreen and App.kt's navigation).

struct RootView: View {
    @Environment(TravelModel.self) private var vm
    @Environment(PlannerModel.self) private var planner
    @State private var tab = 0

    var body: some View {
        @Bindable var vm = vm
        TabView(selection: $tab) {
            NavigationStack { TimelineView() }.tabItem { Label("Timeline", systemImage: "list.bullet.rectangle") }.tag(0)
            NavigationStack { CategoryView(transport: true) }.tabItem { Label("Transport", systemImage: "airplane") }.tag(1)
            NavigationStack { CategoryView(transport: false) }.tabItem { Label("Activities", systemImage: "star") }.tag(2)
            NavigationStack { LodgingView() }.tabItem { Label("Lodging", systemImage: "bed.double") }.tag(3)
            NavigationStack { MoreView() }.tabItem { Label("More", systemImage: "ellipsis.circle") }.tag(4)
        }
        .tint(KL.primary)
        .font(KL.font(15))
        .snack($vm.syncMessage)
        .fullScreenCover(isPresented: $vm.showSetup) { SetupView() }
        .sheet(isPresented: $vm.showTrips) { NavigationStack { TripsView() } }
        .sheet(item: Binding(get: { vm.selectedId.map { IdBox(id: $0) } }, set: { if $0 == nil { vm.close() } })) { box in
            if let item = vm.items.first(where: { $0.id == box.id }) { NavigationStack { DetailView(item: item) } }
        }
        .alert(vm.pendingShareExisting == nil ? "Add \(vm.pendingShare?.name ?? "")?" : "Update \(vm.pendingShareExisting?.name ?? "")?",
               isPresented: Binding(get: { vm.pendingShare != nil }, set: { if !$0 { vm.pendingShare = nil } })) {
            Button(vm.pendingShareExisting == nil ? "Add" : "Update") { vm.acceptShared() }
            Button("Not now", role: .cancel) { vm.pendingShare = nil }
        } message: {
            Text("\(vm.pendingShare?.summary ?? ""). " + ((vm.pendingShare?.sheetUrl.isEmpty ?? true) ? "" : "When \(vm.pendingShare?.from.isEmpty == false ? vm.pendingShare!.from : "they") change the plan, your copy updates too."))
        }
        .alert("Set up KL Travel from Claude?", isPresented: Binding(get: { vm.pendingSetup != nil }, set: { if !$0 { vm.pendingSetup = nil } })) {
            Button("Use it") { vm.applySetup() }
            Button("Cancel", role: .cancel) { vm.pendingSetup = nil }
        } message: {
            Text((vm.pendingSetup?.lines() ?? []).joined(separator: "\n") + ((vm.pendingSetup?.skipped.isEmpty ?? true) ? "" : "\n\nLeft out: " + vm.pendingSetup!.skipped.joined(separator: ", ")))
        }
        .onChange(of: vm.openGroup) { _, open in if open { tab = 4 } }
    }
}

struct IdBox: Identifiable { let id: String }

// MARK: Timeline

struct TimelineView: View {
    @Environment(TravelModel.self) private var vm
    @State private var collapsed: Set<LocalDate> = []

    var body: some View {
        let layovers = Layovers.find(vm.items) { vm.flightCache($0) }
        let rows = buildRows(vm.items, layovers, collapsed: collapsed)
        List {
            Section { Banners() }
            ForEach(rows) { row in
                switch row {
                case .header(let d): DayHeader(date: d, collapsed: collapsed.contains(d)) { if collapsed.contains(d) { collapsed.remove(d) } else { collapsed.insert(d) } }
                case .connection(let l): LayoverCard(layover: l)
                case .entry(let i): EntryRow(item: i).contentShape(Rectangle()).onTapGesture { vm.open(i.id) }
                }
            }
            if vm.items.isEmpty && !vm.syncing {
                Text(vm.activeTrip == nil ? "Pick or add a trip to start." : "Nothing here yet. Pull down to sync this trip's sheet.")
                    .foregroundStyle(.secondary).font(KL.font(15))
            }
        }
        .listStyle(.plain)
        .refreshable { await vm.refreshAll() }
        .navigationTitle(vm.activeTrip?.name ?? "KL Travel")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button { vm.openTrips() } label: { Image(systemName: "suitcase") } }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { vm.openGroup = true } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "person.2")
                        if vm.shareCount > 0 { Text("\(vm.shareCount)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(3).background(KL.secondary, in: Circle()).offset(x: 8, y: -6) }
                    }
                }.accessibilityIdentifier("open_group")
                Menu {
                    Button("Share with KL Travel users") { vm.openShareDialog() }
                    Button("Share a web link") { vm.openShareDialog(web: true) }
                    ShareLink("Share as text", item: TripSummary.text(vm.activeTrip?.name ?? "", vm.items))
                    if let ics = icsFile() { ShareLink("Add to calendar (.ics)", item: ics) }
                } label: { Image(systemName: "square.and.arrow.up") }
            }
        }
        .sheet(isPresented: Binding(get: { vm.shareDialog }, set: { vm.shareDialog = $0 })) { ShareTripView() }
    }

    func icsFile() -> URL? {
        guard !vm.items.isEmpty else { return nil }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(TripShare.fileName(vm.activeTrip?.name ?? "Trip").replacingOccurrences(of: ".kltrip", with: ".ics"))
        try? CalendarExport.ics(vm.activeTrip?.name ?? "Trip", vm.items).write(to: u, atomically: true, encoding: .utf8)
        return u
    }
}

struct Banners: View {
    @Environment(TravelModel.self) private var vm
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let s = SyncBadge.text(lastSync: vm.lastSync > 0 ? LocalDateTime.from(Date(timeIntervalSince1970: Double(vm.lastSync) / 1000)) : nil, now: .now(), online: true) {
                Text(s).font(KL.font(13)).foregroundStyle(.secondary)
            }
            if let info = vm.sharedInfo() {
                Text(info.cantRead ? "Not getting updates from \(info.from.isEmpty ? "the person who shared it" : info.from)." : "Shared by \(info.from.isEmpty ? "someone" : info.from). Updates when they change it.")
                    .font(KL.font(13)).foregroundStyle(info.cantRead ? KL.warn : .secondary)
            }
            ForEach(vm.expiryWarnings(), id: \.doc.id) { w in
                Label(w.message, systemImage: "exclamationmark.triangle").font(KL.font(13)).foregroundStyle(w.level == .WARN ? KL.warn : KL.error)
            }
            if vm.syncing { ProgressView().frame(maxWidth: .infinity) }
        }
    }
}

struct DayHeader: View {
    @Environment(TravelModel.self) private var vm
    let date: LocalDate; let collapsed: Bool; let toggle: () -> Void
    var body: some View {
        HStack {
            Text(Fmt.dayHeading(date)).font(KL.font(16, .semibold))
            Spacer()
            if let w = vm.weather[date] { Text(w.short()).font(KL.font(13)).foregroundStyle(.secondary) }
            Image(systemName: collapsed ? "chevron.down" : "chevron.up").foregroundStyle(.secondary)
        }.contentShape(Rectangle()).onTapGesture(perform: toggle).listRowBackground(KL.background)
    }
}

struct LayoverCard: View {
    let layover: Layover
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Label(layover.headText, systemImage: "clock.arrow.2.circlepath").font(KL.font(15, .semibold))
                Text(layover.timesText).font(KL.font(13))
                if !layover.noteText.isEmpty { Text(layover.noteText).font(KL.font(13)).foregroundStyle(layover.level == .MISSED ? KL.error : .secondary) }
            }
        }.listRowSeparator(.hidden)
    }
}

struct EntryRow: View {
    @Environment(TravelModel.self) private var vm
    let item: TripItem
    var body: some View {
        let slots = CardLayout.decode(vm.prefs.cardFields)
        let details = [item.flight, item.seat.isEmpty ? "" : "Seat \(item.seat)", item.confirmation.isEmpty ? "" : "Conf. \(item.confirmation)"].filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).frame(width: 22).foregroundStyle(KL.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(time).font(KL.font(13)).foregroundStyle(.secondary)
                    Text(item.title).font(KL.font(16, .medium)).strikethrough(item.skipped)
                    ForEach(CardLayout.lines(item, details: details, slots), id: \.self) { Text($0.text).font(KL.font(13)).foregroundStyle(.secondary) }
                    if item.skipped { Text("Didn't do it").font(KL.font(12, .semibold)).foregroundStyle(KL.warn) }
                }
                Spacer()
                VStack(alignment: .trailing) {
                    if vm.prefs.cardShowCost, let c = item.cost, c > 0 { Text(vm.costText(c, item.currency, item.paid)).font(KL.font(12)).foregroundStyle(.secondary) }
                    if vm.shotKeys.contains(ConfirmShots.key(item)) { Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary) }
                }
            }
            RowPhotoView(item: item)
        }.padding(.vertical, 4).opacity(item.skipped ? 0.6 : 1)
    }
    var time: String {
        guard let s = item.start else { return "All day" }
        return Fmt.clock(s) + (item.end.map { " – " + Fmt.clock($0) } ?? "")
    }
    var icon: String {
        switch item.kind {
        case .FLIGHT: "airplane"
        case .HOTEL_IN: "bed.double"
        case .HOTEL_OUT: "door.left.hand.open"
        case .EVENT: Categories.isTransport(item) ? "car" : Categories.placeNoun(item.type) == "restaurant" ? "fork.knife" : "star"
        }
    }
}

/// The picture on a Timeline / Transport / Activities row (5.14.0): a place photo or the plane/ferry/train.
struct RowPhotoView: View {
    @Environment(TravelModel.self) private var vm
    let item: TripItem
    @State private var file: URL?
    var body: some View {
        Group {
            if let f = file, let img = UIImage(contentsOfFile: f.path) {
                Image(uiImage: img).resizable().scaledToFill().frame(height: 140).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("row_photo_\(item.id)")
            }
        }.task(id: item.id) { file = await load() }
    }
    func load() async -> URL? {
        let own = UserPhotos.itemFile(vm.env, item.id)
        if UserPhotos.has(own) { return own }
        if Categories.isTransport(item) {
            switch TransportImages.forItem(item, livePlane: FlightUpdater.plane(vm.prefs, item.id)) {
            case .search(let p): return (try? await TransportPhotoClient.fetch(vm.env, p))?.file
            case .myVehicle:
                if UserPhotos.has(UserPhotos.vehicleFile(vm.env)) { return UserPhotos.vehicleFile(vm.env) }
                if let p = TransportImages.vehiclePlan(vm.prefs.myVehicle) { return (try? await TransportPhotoClient.fetch(vm.env, p))?.file }
                return nil
            case .none: return nil
            }
        }
        if Categories.wantsPlacePhoto(item) || item.kind == .HOTEL_IN {
            if let c = PlacePhotoClient.cached(vm.env, item.location.isEmpty ? item.title : item.location, item.address) { return c.file }
            return (try? await PlacePhotoClient.fetch(vm.env, item.location.isEmpty ? item.title : item.location, item.address))?.file
        }
        return nil
    }
}

// MARK: Transportation / Activities

struct CategoryView: View {
    @Environment(TravelModel.self) private var vm
    let transport: Bool
    var body: some View {
        let list = vm.items.filter { transport ? Categories.isTransport($0) : Categories.isActivity($0) }
        List {
            ForEach(list) { i in EntryRow(item: i).contentShape(Rectangle()).onTapGesture { vm.open(i.id) } }
            if list.isEmpty { Text(transport ? "No flights or rides yet." : "No activities yet.").foregroundStyle(.secondary) }
        }
        .listStyle(.plain).refreshable { await vm.refreshAll() }
        .navigationTitle(transport ? "Transportation" : "Activities")
    }
}

// MARK: Lodging

struct LodgingView: View {
    @Environment(TravelModel.self) private var vm
    var body: some View {
        List {
            ForEach(vm.hotels) { h in
                let site = TravelHotels.forHotel(h.name, website: h.website)
                let checkIn = TripBuilder.lateCheckIn(vm.items, LocalDate.parse(h.checkInDate) ?? .now())
                VStack(alignment: .leading, spacing: 6) {
                    Text(h.name).font(KL.font(17, .semibold))
                    Text("\(h.checkInDate) → \(h.checkOutDate)").font(KL.font(13)).foregroundStyle(.secondary)
                    if let ci = h.checkInTime { Text("Check-in \(LocalTime.parse(ci)?.clock12 ?? ci)").font(KL.font(13)) }
                    else { Text("Check-in about \(Fmt.clock(checkIn))" + (checkIn.time.hour == 15 && checkIn.time.minute == 0 ? "" : " (after your flight lands)")).font(KL.font(13)) }
                    if !h.address.isEmpty { Button(h.address) { openURL(mapsURL(h.address)) }.font(KL.font(13)) }
                    if !h.confirmation.isEmpty { Text("Confirmation \(h.confirmation)").font(KL.font(13)).textSelection(.enabled) }
                    if let c = h.cost, c > 0 { Text(vm.costText(c, h.currency, h.paid)).font(KL.font(13)) }
                    HStack {
                        Button("Manage booking") { openURL(site.url) }.buttonStyle(.bordered)
                        if !h.phone.isEmpty { Button("Call") { openURL("tel:" + h.phone.filter { "+0123456789".contains($0) }) }.buttonStyle(.bordered) }
                    }
                    ShotsStrip(key: ConfirmShots.key(h))
                }.padding(.vertical, 6)
            }
            if vm.hotels.isEmpty { Text("No lodging yet.").foregroundStyle(.secondary) }
        }
        .listStyle(.plain).refreshable { await vm.refreshAll() }
        .navigationTitle("Lodging")
    }
}

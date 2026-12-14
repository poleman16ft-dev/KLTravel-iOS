import SwiftUI
import PhotosUI
import LocalAuthentication
import UniformTypeIdentifiers
import KLTravelCore

// More menu and the screens behind it (ports of App.kt MoreMenu, SettingsScreen, ExpensesScreen, ToolsScreen,
// ChecklistScreen, GroupScreen, VaultScreen, TripsScreen, SetupWizard, ChangelogScreen, ProSection).

struct MoreView: View {
    @Environment(AppState.self) private var app
    @Environment(TravelModel.self) private var vm
    @State private var groupOpen = false
    var body: some View {
        List {
            Section("Appearance") {
                Picker("Theme", selection: Binding(get: { app.themeMode }, set: { app.setTheme($0) })) {
                    Text("Phone").tag("phone"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }.pickerStyle(.segmented).accessibilityIdentifier("theme_picker")
            }
            Section("On the trip") {
                NavigationLink { ExpensesView() } label: { Label("Expenses & budget", systemImage: "dollarsign.circle") }
                NavigationLink { ToolsView() } label: { Label("Tools", systemImage: "wrench.and.screwdriver") }
                NavigationLink(isActive: $groupOpen) { GroupView() } label: { Label("Group", systemImage: "person.2") }
                NavigationLink { VaultView() } label: { Label("Document vault", systemImage: "lock.doc") }
                Button { vm.openTrips() } label: { Label("Trips", systemImage: "suitcase") }
            }
            Section("Planner") {
                NavigationLink { PlannerAddView() } label: { Label("Add to the sheet", systemImage: "plus.square") }
                NavigationLink { InboxView() } label: { Label("Email import", systemImage: "tray.and.arrow.down") }
                NavigationLink { PlannerSettingsView() } label: { Label("Planner settings", systemImage: "gearshape.2") }
            }
            Section("Settings") {
                NavigationLink { SettingsView() } label: { Label("Travel settings", systemImage: "gearshape") }
                Button { vm.startSetup() } label: { Label("Run setup again", systemImage: "sparkles") }
                NavigationLink { ChangelogView() } label: { Label("What's new", systemImage: "list.star") }
                NavigationLink { PrivacyView() } label: { Label("Privacy", systemImage: "hand.raised") }
            }
            Section { Text("KL Travel \(AppInfo.version) for iPhone").font(KL.font(12)).foregroundStyle(.secondary) }
        }
        .navigationTitle("More")
        .onChange(of: vm.openGroup) { _, o in if o { groupOpen = true; vm.openGroup = false } }
    }
}

// MARK: Trips

struct TripsView: View {
    @Environment(TravelModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = ""
    @State private var editing: Trip?
    var body: some View {
        List {
            Section("Your trips") {
                ForEach(vm.trips) { t in
                    Button { vm.selectTrip(t.id); dismiss() } label: {
                        VStack(alignment: .leading) {
                            HStack { Text(t.name).font(KL.font(16, .medium)); if t.id == vm.activeTrip?.id { Image(systemName: "checkmark").foregroundStyle(KL.secondary) } }
                            Text(spanText(vm.spans[t.id], !t.sheetUrl.isEmpty)).font(KL.font(12)).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { vm.deleteTrip(t.id) }
                        Button("Edit") { editing = t }
                    }
                }
            }
            Section("Add a trip") {
                TextField("Name", text: $name)
                TextField("Google Sheets link", text: $link).textInputAutocapitalization(.never).keyboardType(.URL)
                if let e = vm.tripError { Text(e).foregroundStyle(KL.error).font(KL.font(13)) }
                Button("Add") { if vm.addTrip(name, link) { name = ""; link = ""; dismiss() } }.disabled(name.trimmed.isEmpty && link.trimmed.isEmpty)
            }
        }
        .navigationTitle("Trips")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        .sheet(item: $editing) { t in TripEditView(trip: t) }
    }
    func spanText(_ s: TripSpan?, _ hasLink: Bool) -> String {
        guard hasLink else { return "No sheet link yet" }
        guard let s, let a = s.firstDate.flatMap(LocalDate.parse), let b = s.lastDate.flatMap(LocalDate.parse) else { return "Not synced yet" }
        return (a == b ? Fmt.medium(a) : "\(Fmt.medium(a)) to \(Fmt.medium(b))") + " · \(s.n) \(s.n == 1 ? "event" : "events")"
    }
}

struct TripEditView: View {
    @Environment(TravelModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    @State private var name = ""
    @State private var link = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Google Sheets link", text: $link).textInputAutocapitalization(.never)
                if let e = vm.tripError { Text(e).foregroundStyle(KL.error) }
            }
            .navigationTitle("Edit trip")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Save") { vm.renameTrip(trip.id, name); if vm.setTripLink(trip.id, link) { dismiss() } } }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { name = trip.name; link = trip.sheetUrl }
        }
    }
}

// MARK: Settings

struct SettingsView: View {
    @Environment(TravelModel.self) private var vm
    @State private var mapsKey = ""
    @State private var flightKey = ""
    @State private var vehicle = ""
    @State private var vehiclePick: PhotosPickerItem?
    @State private var exportURL: URL?
    @State private var importing = false
    var body: some View {
        let p = vm.prefs
        Form {
            Section("Maps key (free Geoapify or Google)") {
                SecureField("Geoapify key or AIza…", text: $mapsKey).textInputAutocapitalization(.never)
                Button("Save key") { p.mapsKey = mapsKey.trimmingCharacters(in: .whitespaces); vm.syncMessage = mapsKey.isEmpty ? "Maps key removed" : (Geoapify.isKey(mapsKey) ? "Geoapify key saved" : "Maps key saved") }
                Text("Free, no card: sign up at Geoapify with Google, make a project, and paste its API key here (3,000 lookups a day). Drive times have no live traffic, transit is approximate, photos come from Wikipedia and lounges open in Google Maps. A Google key (starts with AIza) still works; restrict it to the iOS app com.kl.travel.").font(KL.font(12)).foregroundStyle(.secondary)
                Button("Get a free Geoapify key") { openURL(Geoapify.SIGNUP_URL) }
                Toggle("Live traffic for drives", isOn: Binding(get: { p.liveTraffic }, set: { p.liveTraffic = $0 }))
            }
            Section("Flight updates") {
                Picker("Provider", selection: Binding(get: { p.flightProvider }, set: { p.flightProvider = $0 })) {
                    Text("AeroDataBox (RapidAPI)").tag("aerodatabox"); Text("aviationstack").tag("aviationstack")
                }
                SecureField("API key", text: $flightKey)
                Button("Save key") { p.flightKey = flightKey; vm.syncMessage = "Flight key saved" }
                Stepper("Monthly limit: \(p.flightMonthlyCap) (used \(p.flightCallsThisMonth))", value: Binding(get: { p.flightMonthlyCap }, set: { p.flightMonthlyCap = $0 }), in: 0...5000, step: 10)
            }
            Section("Costs") {
                Picker("Show costs in", selection: Binding(get: { vm.showCurrency }, set: { vm.changeShowCurrency($0) })) {
                    ForEach(Money.ISO_SORTED, id: \.self) { Text($0).tag($0) }
                }
            }
            Section("Lounge access") {
                ForEach(SetupLink.LOUNGE_CODES, id: \.self) { l in
                    Toggle(l.label, isOn: Binding(get: { p.loungePrograms.contains(l) }, set: { on in var s = p.loungePrograms; if on { s.insert(l) } else { s.remove(l) }; p.loungePrograms = s }))
                }
                Picker("Your airline status alliance", selection: Binding(get: { p.statusAlliance }, set: { p.statusAlliance = $0 })) {
                    Text("Any").tag(Alliance?.none); ForEach(Alliance.allCases, id: \.self) { Text($0.label).tag(Alliance?.some($0)) }
                }
            }
            Section("Alerts and leave-by") {
                Toggle("Alerts", isOn: Binding(get: { p.alertsEnabled }, set: { p.alertsEnabled = $0 }))
                Stepper("Extra time before events: \(p.leaveBufferMin) min", value: Binding(get: { p.leaveBufferMin }, set: { p.leaveBufferMin = $0 }), in: 0...120, step: 5)
                Stepper("At the airport before flights: \(p.airportBufferMin) min", value: Binding(get: { p.airportBufferMin }, set: { p.airportBufferMin = $0 }), in: 30...240, step: 15)
                Stepper("Remind me \(p.alertLeadMin) min before leaving", value: Binding(get: { p.alertLeadMin }, set: { p.alertLeadMin = $0 }), in: 0...120, step: 5)
                Picker("Default way to travel", selection: Binding(get: { p.defaultMode }, set: { p.defaultMode = $0 })) { ForEach(TravelMode.allCases, id: \.self) { Text($0.label).tag($0.rawValue) } }
                Toggle("Start routes from my location", isOn: Binding(get: { p.useMyLocation }, set: { p.useMyLocation = $0; if $0 { Locator.shared.ask() } }))
            }
            Section("Shared trips") {
                Picker("Check for updates", selection: Binding(get: { p.sharedCheckMin }, set: { vm.setSharedCheck($0) })) {
                    ForEach(SharedCheck.OPTIONS, id: \.self) { Text(SharedCheck.label($0)).tag($0) }
                }
                Text(SharedCheck.explain(p.sharedCheckMin)).font(KL.font(12)).foregroundStyle(.secondary)
            }
            Section("Card details") { CardDetailsEditor() }
            Section("My vehicle") {
                TextField("e.g. 2019 Toyota RAV4", text: $vehicle).onSubmit { p.myVehicle = vehicle }
                PhotosPicker(selection: $vehiclePick, matching: .images) { Text("Use my own photo") }
            }
            Section("Keep Google free") {
                ForEach(GoogleApi.allCases, id: \.self) { api in
                    Stepper("\(api.label): \(GoogleUsage.used(p, api))/\(GoogleUsage.cap(p, api))", value: Binding(get: { GoogleUsage.cap(p, api) }, set: { GoogleUsage.setCap(p, api, $0) }), in: 0...20000, step: 100)
                }
            }
            Section("Backup") {
                Button("Save a backup file") {
                    let u = FileManager.default.temporaryDirectory.appendingPathComponent("KLTravel-backup.json")
                    try? vm.backupText().write(to: u, atomically: true, encoding: .utf8); exportURL = u
                }
                if let u = exportURL { ShareLink("Share the backup", item: u) }
                Button("Restore from a file") { importing = true }
                Text("A backup works on Android and iPhone alike. Email passwords and Google sign-in aren't in it.").font(KL.font(12)).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Travel settings")
        .onAppear { mapsKey = p.mapsKey; flightKey = p.flightKey; vehicle = p.myVehicle }
        .onChange(of: vm.restoreTick) { _, _ in mapsKey = p.mapsKey; flightKey = p.flightKey; vehicle = p.myVehicle }
        .onChange(of: vehiclePick) { _, it in
            Task { if let d = try? await it?.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                try? img.jpegData(compressionQuality: 0.88)?.write(to: UserPhotos.vehicleFile(vm.env)) } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .data]) { r in
            if case .success(let u) = r { let s = u.startAccessingSecurityScopedResource(); defer { if s { u.stopAccessingSecurityScopedResource() } }
                if let t = try? String(contentsOf: u, encoding: .utf8) { vm.restoreBackup(t) } }
        }
    }
}

struct CardDetailsEditor: View {
    @Environment(TravelModel.self) private var vm
    @State private var slots: [CardSlot] = []
    var body: some View {
        ForEach(Array(slots.enumerated()), id: \.element.field) { i, s in
            HStack {
                Toggle(s.field.label, isOn: Binding(get: { s.enabled }, set: { _ in save(CardLayout.toggle(slots, i)) }))
                Button { save(CardLayout.move(slots, i, -1)) } label: { Image(systemName: "arrow.up") }.buttonStyle(.borderless).disabled(i == 0)
                Button { save(CardLayout.move(slots, i, 1)) } label: { Image(systemName: "arrow.down") }.buttonStyle(.borderless).disabled(i == slots.count - 1)
            }
        }
        Toggle("Show the cost", isOn: Binding(get: { vm.prefs.cardShowCost }, set: { vm.prefs.cardShowCost = $0 }))
            .onAppear { slots = CardLayout.decode(vm.prefs.cardFields) }
    }
    func save(_ s: [CardSlot]) { slots = s; vm.prefs.cardFields = CardLayout.encode(s) }
}

// MARK: Expenses

struct ExpensesView: View {
    @Environment(TravelModel.self) private var vm
    @State private var amount = ""
    @State private var currency = "USD"
    @State private var category = "Food"
    @State private var note = ""
    @State private var paidBy = ""
    @State private var photo: PhotosPickerItem?
    @State private var people = ""
    var body: some View {
        Form {
            Section("Add an expense") {
                TextField("Amount", text: $amount).keyboardType(.decimalPad)
                Picker("Currency", selection: $currency) { ForEach(Money.ISO_SORTED, id: \.self) { Text($0).tag($0) } }
                Picker("Category", selection: $category) { ForEach(Budget.CATEGORIES, id: \.self) { Text($0).tag($0) } }
                TextField("Note", text: $note)
                if !vm.travellers.isEmpty { Picker("Paid by", selection: $paidBy) { ForEach(vm.travellers, id: \.self) { Text($0).tag($0) } } }
                Button("Add") { add() }.disabled(Double(amount.replacingOccurrences(of: ",", with: "")) == nil)
                PhotosPicker(selection: $photo, matching: .images) { Label("Scan a receipt", systemImage: "doc.text.viewfinder") }
                if vm.scanning { ProgressView("Reading the receipt…") }
            }
            if let d = vm.receiptDraft { ReceiptReview(draft: d) }
            Section("Budget vs. actual (USD)") {
                ForEach(Budget.compare(vm.plannedByCategory, vm.expenses), id: \.category) { r in
                    HStack { Text(r.category); Spacer(); Text("\(vm.usdText(r.spent)) of \(vm.usdText(r.planned))").font(KL.font(13)).foregroundStyle(r.left < 0 ? KL.error : .secondary) }
                }
                HStack { Text("Planned total").bold(); Spacer(); Text(vm.usdText(vm.plannedTotal)) }
            }
            Section("Splitting costs") {
                TextField("Travellers (comma separated)", text: $people).onSubmit { vm.saveTravellers(Split.parseNames(people)) }
                let bal = Split.balances(vm.expenses, vm.travellers)
                ForEach(Split.settle(bal, order: vm.travellers), id: \.self) { t in Text("\(t.from) pays \(t.to) \(vm.usdText(t.amount))").font(KL.font(14)) }
            }
            Section("Spent") {
                ForEach(vm.expenses) { e in
                    VStack(alignment: .leading) {
                        HStack { Text(e.category).bold(); Spacer(); Text(vm.usdText(e.amount)) }
                        Text([e.date, e.note, e.currency != "USD" && e.originalAmount > 0 ? Money.format(e.originalAmount, e.currency) : "", e.paidBy].filter { !$0.isEmpty }.joined(separator: " · ")).font(KL.font(12)).foregroundStyle(.secondary)
                    }.swipeActions { Button("Delete", role: .destructive) { vm.deleteExpense(e) } }
                }
            }
        }
        .navigationTitle("Expenses")
        .onAppear { people = vm.travellers.joined(separator: ", "); currency = vm.showCurrency; paidBy = vm.travellers.first ?? "" }
        .onChange(of: photo) { _, it in
            Task {
                guard let d = try? await it?.loadTransferable(type: Data.self) else { return }
                let dir = vm.env.dir("receipts"), f = dir.appendingPathComponent("r\(SheetRepository.nowMs()).jpg")
                if let img = UIImage(data: d), let j = img.jpegData(compressionQuality: 0.8) { try? j.write(to: f); await vm.scanReceipt(f) }
                photo = nil
            }
        }
    }
    func add() {
        guard let a = Double(amount.replacingOccurrences(of: ",", with: "")) else { return }
        Task {
            let usd = currency == "USD" ? a : ((try? await vm.toUsd(a, currency)) ?? a)
            vm.addExpense(category, usd, note, currency: currency, originalAmount: currency == "USD" ? 0 : a, paidBy: paidBy)
            amount = ""; note = ""
        }
    }
}

struct ReceiptReview: View {
    @Environment(TravelModel.self) private var vm
    let draft: TravelModel.ReceiptDraft
    @State private var amount = ""
    @State private var currency = "USD"
    @State private var category = "Other"
    @State private var note = ""
    @State private var date = Date()
    var body: some View {
        Section("Check the receipt") {
            if !draft.readOk { Text("Couldn't read the text. Fill it in below.").foregroundStyle(KL.warn) }
            TextField("Total", text: $amount).keyboardType(.decimalPad)
            Picker("Currency", selection: $currency) { ForEach(Money.ISO_SORTED, id: \.self) { Text($0).tag($0) } }
            Picker("Category", selection: $category) { ForEach(Budget.CATEGORIES, id: \.self) { Text($0).tag($0) } }
            TextField("Merchant / note", text: $note)
            DatePicker("Date", selection: $date, displayedComponents: .date)
            HStack {
                Button("Save") {
                    guard let a = Double(amount) else { return }
                    Task {
                        let usd = currency == "USD" ? a : ((try? await vm.toUsd(a, currency)) ?? a)
                        vm.saveReceipt(category, usd: usd, note: note, date: LocalDateTime.from(date).date, currency: currency, original: currency == "USD" ? 0 : a)
                    }
                }.buttonStyle(.borderedProminent)
                Button("Discard", role: .destructive) { vm.discardReceipt() }.buttonStyle(.bordered)
            }
        }
        .onAppear {
            let p = draft.parsed
            amount = p.total.map { String(format: "%.2f", $0) } ?? ""; currency = p.currency.isEmpty ? vm.showCurrency : p.currency
            category = p.category; note = p.merchant; if let d = p.date { date = d.atStartOfDay().toDate() }
        }
    }
}

// MARK: Tools

struct ToolsView: View {
    @Environment(TravelModel.self) private var vm
    @State private var amount = "1"
    @State private var items: [CheckItem] = []
    @State private var newItem = ""
    var body: some View {
        Form {
            Section("Currency converter") {
                HStack {
                    TextField("From", text: Binding(get: { vm.fxFrom }, set: { vm.setFxPair($0, vm.fxTo) })).textInputAutocapitalization(.characters)
                    Button { vm.swapFx() } label: { Image(systemName: "arrow.left.arrow.right") }.buttonStyle(.borderless)
                    TextField("To", text: Binding(get: { vm.fxTo }, set: { vm.setFxPair(vm.fxFrom, $0) })).textInputAutocapitalization(.characters)
                }
                TextField("Amount", text: $amount).keyboardType(.decimalPad)
                if vm.fxLoading { ProgressView() }
                if let r = vm.fxRate, let a = Double(amount) {
                    Text("\(Money.format(a, r.from)) = \(Money.format(a * r.rate, r.to))").font(KL.font(18, .semibold))
                    Text("Rate \(r.rate) · \(r.date)" + (r.stale ? " · saved rate (offline)" : "")).font(KL.font(12)).foregroundStyle(.secondary)
                }
                if let e = vm.fxError { Text(e).foregroundStyle(KL.warn) }
                Button("Make \(vm.fxTo) my default") { vm.setFxDefault(vm.fxTo) }
            }
            Section("Packing and to-do") {
                ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                    Button { items[i].done.toggle(); save() } label: { Label(it.text, systemImage: it.done ? "checkmark.square" : "square") }.foregroundStyle(it.done ? .secondary : .primary)
                }.onDelete { items.remove(atOffsets: $0); save() }
                HStack { TextField("Add an item", text: $newItem); Button("Add") { items.append(CheckItem(newItem.trimmed)); newItem = ""; save() }.disabled(newItem.trimmed.isEmpty) }
                Button("Add the starter list") { items = Checklist.withStarter(items); save() }
            }
        }
        .navigationTitle("Tools")
        .task { await vm.loadRate(); items = vm.prefs.checklist(vm.prefs.activeTripId) }
    }
    func save() { vm.prefs.setChecklist(vm.prefs.activeTripId, items) }
}

// MARK: Group

struct GroupView: View {
    @Environment(TravelModel.self) private var vm
    @State private var email = ""
    var body: some View {
        let g = vm.group
        List {
            Section("You") {
                Toggle("Show me on this trip's group map", isOn: Binding(get: { g.isOn() }, set: { on in Task { await g.setSharing(on) } }))
                Toggle("Share with all my trips", isOn: Binding(get: { g.allTrips }, set: { on in Task { await g.setAllTrips(on) } }))
                Picker("How you share", selection: Binding(get: { g.method }, set: { g.method = $0 })) { ForEach(GroupMethod.allCases, id: \.self) { Text($0.label).tag($0) } }
                if g.method == .GOOGLE_MAPS {
                    TextField("Google Maps location-sharing link", text: Binding(get: { g.mapsLink }, set: { g.mapsLink = TripGroup.findMapsLink($0) ?? $0 })).textInputAutocapitalization(.never)
                }
                Toggle("Send my spot at 5% battery", isOn: Binding(get: { g.lowAlertOn }, set: { g.lowAlertOn = $0 }))
                Picker("Again", selection: Binding(get: { g.lowAlertRepeat }, set: { g.lowAlertRepeat = $0 })) { ForEach(LowAlert.Repeat.allCases, id: \.self) { Text($0.label).tag($0) } }
            }
            Section("Everyone in this group") {
                if g.loading { ProgressView() }
                ForEach(g.members, id: \.key) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(m.key == g.myEmail ? "\(m.name) (you)" : m.name).font(KL.font(16, .medium))
                        if m.method == .GOOGLE_MAPS && m.lowBatteryAt == nil { Text("Shares with Google Maps").font(KL.font(12)).foregroundStyle(.secondary) }
                        else { Text("Last seen " + TripGroup.ageText(m.updated)).font(KL.font(12)).foregroundStyle(.secondary) }
                        if let b = TripGroup.batteryText(m) { Label(b, systemImage: batteryIcon(m.battery ?? 0)).font(KL.font(12)).accessibilityIdentifier("battery_\(m.key)") }
                        if m.lowBatteryAt != nil { Text("Phone almost dead").font(KL.font(12, .semibold)).foregroundStyle(KL.error) }
                        HStack {
                            if m.hasSpot { Button("Route") { openURL(directionsURL(TripGroup.dest(m), mode: .DRIVE)) }.buttonStyle(.bordered).accessibilityIdentifier("route_\(m.key)") }
                            if !m.mapsLink.isEmpty { Button("Google Maps") { openURL(m.mapsLink) }.buttonStyle(.bordered) }
                            if m.method == .TRIP_SHEET && m.key != g.myEmail { Button("Ping") { Task { await g.ping(m) } }.buttonStyle(.bordered) }
                        }.font(KL.font(13))
                    }
                }
                ForEach(g.sharedOnly, id: \.self) { Text("\($0) (has the trip, not on the map)").font(KL.font(13)).foregroundStyle(.secondary) }
                Button("Ask everyone for their location") { Task { await g.pingEveryone() } }
            }
            Section("Add someone") {
                TextField("Their Google email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                Button("Add") { Task { await g.addPerson(email); email = "" } }
            }
        }
        .navigationTitle("Group")
        .onAppear { g.openScreen() }
        .onDisappear { g.closeScreen() }
        .snack(Binding(get: { g.message }, set: { g.message = $0 }))
    }
    func batteryIcon(_ b: Int) -> String { b <= 10 ? "battery.0" : b <= 40 ? "battery.25" : b <= 70 ? "battery.50" : b < 95 ? "battery.75" : "battery.100" }
}

// MARK: Vault

struct VaultView: View {
    @Environment(TravelModel.self) private var vm
    @State private var label = "Passport"
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var viewing: VaultDoc?
    var body: some View {
        Group {
            if !vm.vaultUnlocked {
                VStack(spacing: 16) {
                    Image(systemName: "lock.doc").font(.system(size: 48))
                    Text("Your passport, visa, tickets and insurance stay on this phone only.").multilineTextAlignment(.center)
                    Button("Unlock") { unlock() }.buttonStyle(.borderedProminent)
                }.padding()
            } else {
                List {
                    Section("Add") {
                        Picker("Kind", selection: $label) { ForEach(VaultDoc.LABELS, id: \.self) { Text($0) } }
                        Button("Add a PDF") { importing = true }
                        PhotosPicker(selection: $photo, matching: .images) { Text("Add a photo") }
                    }
                    Section("Documents") {
                        ForEach(vm.vaultDocs) { d in
                            VStack(alignment: .leading) {
                                Text("\(d.label): \(d.name)").font(KL.font(15, .medium))
                                ExpiryField(doc: d)
                            }.onTapGesture { viewing = d }
                            .swipeActions { Button("Delete", role: .destructive) { vm.deleteDoc(d.id) } }
                        }
                    }
                }
            }
        }
        .navigationTitle("Document vault")
        .onDisappear { vm.lockVault() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { r in
            if case .success(let u) = r { let s = u.startAccessingSecurityScopedResource(); defer { if s { u.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: u) { vm.importDoc(d, name: u.lastPathComponent, mime: "application/pdf", label: label) } }
        }
        .onChange(of: photo) { _, it in Task { if let d = try? await it?.loadTransferable(type: Data.self) { vm.importDoc(d, name: "Photo", mime: "image/jpeg", label: label) }; photo = nil } }
        .sheet(item: $viewing) { d in
            if d.isPdf { QuickLookView(url: vm.vaultFile(d.id)) } else if let img = UIImage(contentsOfFile: vm.vaultFile(d.id).path) { ZoomImage(image: img) }
        }
    }
    func unlock() {
        let ctx = LAContext()
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open your document vault") { ok, _ in
            Task { @MainActor in if ok { vm.unlockVault() } }
        }
    }
}

struct ExpiryField: View {
    @Environment(TravelModel.self) private var vm
    let doc: VaultDoc
    var body: some View {
        DatePicker("Expires", selection: Binding(get: { LocalDate.parse(doc.expires)?.atStartOfDay().toDate() ?? Date() },
                                                 set: { vm.setDocExpiry(doc.id, LocalDateTime.from($0).date.description) }), displayedComponents: .date).font(KL.font(13))
    }
}

import QuickLook
struct QuickLookView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> QLPreviewController { let c = QLPreviewController(); c.dataSource = context.coordinator; return c }
    func updateUIViewController(_ c: QLPreviewController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(url: url) }
    final class Coord: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) {
            // Quick Look needs a real extension; the vault keeps files as .bin.
            let t = FileManager.default.temporaryDirectory.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".pdf")
            try? FileManager.default.removeItem(at: t); try? FileManager.default.copyItem(at: url, to: t); self.url = t
        }
        func numberOfPreviewItems(in c: QLPreviewController) -> Int { 1 }
        func previewController(_ c: QLPreviewController, previewItemAt i: Int) -> QLPreviewItem { url as NSURL }
    }
}

// MARK: Setup, What's new, Privacy

struct SetupView: View {
    @Environment(TravelModel.self) private var vm
    @State private var pasted = ""
    @State private var link = ""
    @State private var name = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Image("KLLogo").resizable().scaledToFit().frame(height: 120).frame(maxWidth: .infinity)
                    Text("Welcome to KL Travel. Setup is optional: you can do all of this later in Travel settings.").font(KL.font(15))
                }
                Section("Set up with Claude") {
                    Text("Ask Claude to set KL Travel up for you. It hands back one kltravel://setup link. Paste Claude's whole reply here.").font(KL.font(13))
                    TextField("Paste Claude's reply", text: $pasted, axis: .vertical).lineLimit(3...6)
                    Button("Paste setup from Claude") { if vm.receiveSetup(pasted.isEmpty ? UIPasteboard.general.string : pasted) { } }
                }
                Section("Or add your trip's sheet") {
                    TextField("Trip name", text: $name)
                    TextField("Google Sheets link", text: $link).textInputAutocapitalization(.never)
                    Button("Add trip") { if vm.addTrip(name.isEmpty ? "My trip" : name, link) { vm.finishSetup() } }.disabled(link.trimmed.isEmpty)
                }
                Section("Travel times and maps (free)") {
                    Text("1. Tap the button and sign in to Geoapify with Google.\n2. Make a project (any name, e.g. KL Travel).\n3. Copy its API key and paste it in Travel settings > Maps key. Free, no card, 3,000 lookups a day.").font(KL.font(13))
                    Button("Get a free Geoapify key") { openURL(Geoapify.SIGNUP_URL) }
                }
                Section { Button("Skip for now") { vm.finishSetup() } }
            }.navigationTitle("Setup")
        }
    }
}

struct ChangelogView: View {
    var body: some View {
        let text = (Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        List(Changelog.parse(text), id: \.self) { e in
            VStack(alignment: .leading, spacing: 4) {
                Text(e.title).font(KL.font(16, .semibold)); Text(e.date).font(KL.font(12)).foregroundStyle(.secondary)
                ForEach(e.lines, id: \.self) { Text("• " + $0).font(KL.font(13)) }
            }
        }.navigationTitle("What's new")
    }
}

struct PrivacyView: View {
    var body: some View {
        ScrollView {
            Text("""
            KL Travel reads your trip from your own Google Sheet. Your keys, settings, expenses, documents and screenshots stay on this phone.
            Your location is only used while the app is open (travel times, and the group map if you turn it on). Nothing is sold or shared with advertisers.
            Your document vault and booking screenshots never leave this phone and are not in backups.
            """).font(KL.font(15)).padding()
        }.navigationTitle("Privacy")
    }
}

import Foundation

// Tests of the button-layout logic (ControlsLayout.swift and LayoutRepository.swift).
// Run with scripts/test_layout_linux.sh.

var checks = 0
var failures = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FALHOU (linha \(line)): \(message)")
    }
}

func env(_ w: CGFloat, _ h: CGFloat, landscape: Bool, left: CGFloat = 0, right: CGFloat = 0, scale: CGFloat = 1) -> ControlsEnvironment {
    return ControlsEnvironment(size: CGSize(width: w, height: h),
                               insets: ControlsInsets(top: 0, left: left, bottom: 0, right: right),
                               landscape: landscape, globalScale: scale)
}

// Typical control areas: (name, environment)
let portraitAreas: [(String, ControlsEnvironment)] = [
    ("iPhone 14 retrato", env(390, 457, landscape: false)),
    ("iPhone Pro Max retrato", env(430, 560, landscape: false)),
    ("iPhone SE retrato", env(375, 351, landscape: false)),
]
let landscapeAreas: [(String, ControlsEnvironment)] = [
    ("iPhone 14 paisagem", env(844, 390, landscape: true, left: 47, right: 47)),
    ("iPhone SE paisagem", env(667, 375, landscape: true)),
    ("iPhone Pro Max paisagem", env(932, 430, landscape: true, left: 59, right: 59)),
]

func anyOverlap(_ items: [ControlItem], _ e: ControlsEnvironment, gap: CGFloat) -> String? {
    let shapes = ControlsGeometry.shapes(of: items, env: e)
    for i in 0..<shapes.count {
        for j in (i + 1)..<shapes.count where ControlsGeometry.overlaps(shapes[i].shape, shapes[j].shape, gap: gap) {
            return "\(shapes[i].kind.rawValue) x \(shapes[j].kind.rawValue)"
        }
    }
    return nil
}

func allInside(_ items: [ControlItem], _ e: ControlsEnvironment) -> Bool {
    let visible = ControlsGeometry.visibleRect(e).insetBy(dx: -0.5, dy: -0.5)
    return ControlsGeometry.shapes(of: items, env: e).allSatisfy { visible.contains($0.shape.bounds) }
}

// MARK: - The original layout

for (name, e) in portraitAreas {
    for scale in [CGFloat(0.7), 0.85, 1.0] {
        var e2 = e; e2.globalScale = scale
        let o = anyOverlap(ControlsDefaults.portrait, e2, gap: ControlsGeometry.editorGap)
        check(o == nil, "padrão (\(name), tamanho \(scale)) tem botões se tocando: \(o ?? "")")
        check(allInside(ControlsDefaults.portrait, e2), "padrão (\(name), tamanho \(scale)) sai da área visível")
    }
}
for (name, e) in landscapeAreas {
    for scale in [CGFloat(0.7), 0.85, 1.0] {
        var e2 = e; e2.globalScale = scale
        let o = anyOverlap(ControlsDefaults.landscape, e2, gap: ControlsGeometry.editorGap)
        check(o == nil, "padrão (\(name), tamanho \(scale)) tem botões se tocando: \(o ?? "")")
        check(allInside(ControlsDefaults.landscape, e2), "padrão (\(name), tamanho \(scale)) sai da área visível")
    }
}

// The default sizes are the ones the app always used.
do {
    let e = env(390, 457, landscape: false)
    let dpad = ControlsGeometry.shape(of: ControlsDefaults.portrait[0], env: e)
    if case .circle(_, let r) = dpad { check(abs(r - 390 * 0.185) < 0.01, "raio do direcional em retrato: \(r)") } else { check(false, "direcional deve ser círculo") }
    let l = ControlsGeometry.shape(of: ControlsDefaults.portrait[3], env: e)
    if case .rect(let rect, _) = l {
        check(abs(rect.width - 117) < 0.01, "largura do L em retrato: \(rect.width)")
        check(abs(rect.minX - 390 * 0.04) < 0.01, "L começa a 4% da largura: \(rect.minX)")
    } else { check(false, "L deve ser retângulo") }
    let le = env(844, 390, landscape: true, left: 47, right: 47)
    let a = ControlsGeometry.shape(of: ControlsDefaults.landscape[1], env: le)
    if case .circle(_, let r) = a { check(abs(r - 39) < 0.01, "raio do A em paisagem: \(r)") } else { check(false, "A deve ser círculo") }
}

// MARK: - Clamping

do {
    let e = env(390, 457, landscape: false)
    let far = ControlsGeometry.clampCenter(.dpad, center: CGPoint(x: -500, y: 9999), scale: 1, env: e)
    let shape = ControlsGeometry.makeShape(.dpad, center: far, scale: 1, env: e)
    let visible = ControlsGeometry.visibleRect(e).insetBy(dx: -0.01, dy: -0.01)
    check(visible.contains(shape.bounds), "clamp deixa o direcional dentro da área")

    // A button bigger than the area ends centered, never at an absurd place.
    var big = e; big.globalScale = 2
    let c = ControlsGeometry.clampCenter(.dpad, center: CGPoint(x: 0, y: 0), scale: 2, env: big)
    check(c.x.isFinite && c.y.isFinite, "clamp com botão enorme dá número válido")

    // Notch: in landscape the left inset is respected.
    let le = env(844, 390, landscape: true, left: 47, right: 47)
    let v = ControlsGeometry.visibleRect(le)
    check(v.minX == 47 && v.maxX == 844 - 47, "área visível respeita o notch: \(v)")
    let le2 = env(667, 375, landscape: true)
    check(ControlsGeometry.visibleRect(le2).minX == 12, "sem notch, margem mínima de 12")
}

// MARK: - Moving

for (name, e) in portraitAreas + landscapeAreas {
    let items = e.landscape ? ControlsDefaults.landscape : ControlsDefaults.portrait

    // Drag A onto B: blocked, nothing changes.
    let bCenter = ControlsGeometry.shape(of: items.first { $0.kind == .b }!, env: e).center
    let moved = ControlsEditing.moved(.a, to: bCenter, in: items, env: e)
    check(moved == items, "arrastar A para cima do B deve ser bloqueado (\(name))")

    // Drag the D-pad far away: it stays inside the area and does not touch the others.
    let away = ControlsEditing.moved(.dpad, to: CGPoint(x: -100, y: e.size.height + 100), in: items, env: e)
    check(allInside(away, e), "direcional arrastado para fora continua dentro (\(name))")
    check(anyOverlap(away, e, gap: ControlsGeometry.editorGap) == nil, "direcional arrastado não encosta em outro (\(name))")

    // Drag to a free place: it follows the finger.
    let free = CGPoint(x: e.size.width * 0.5, y: e.size.height * 0.3)
    let toFree = ControlsEditing.moved(.select, to: free, in: items, env: e)
    let landed = ControlsGeometry.shape(of: toFree.first { $0.kind == .select }!, env: e).center
    let tolerance: CGFloat = 1.0
    if ControlsEditing.canPlace(.select, center: free, scale: 1, among: items, env: e) {
        check(abs(landed.x - free.x) < tolerance && abs(landed.y - free.y) < tolerance, "Select segue o dedo até um lugar livre (\(name))")
    }

    // A long random drag never breaks the layout.
    var current = items
    var seed: UInt64 = 12345
    func next() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((seed >> 33) % 1000) / 1000
    }
    let kinds = items.map { $0.kind }
    for _ in 0..<400 {
        let kind = kinds[Int(next() * CGFloat(kinds.count)) % kinds.count]
        let target = CGPoint(x: (next() * 1.4 - 0.2) * e.size.width, y: (next() * 1.4 - 0.2) * e.size.height)
        current = ControlsEditing.moved(kind, to: target, in: current, env: e)
    }
    check(allInside(current, e), "400 arrastes aleatórios mantêm tudo dentro (\(name))")
    check(anyOverlap(current, e, gap: ControlsGeometry.editorGap) == nil, "400 arrastes aleatórios não criam sobreposição (\(name)): \(anyOverlap(current, e, gap: ControlsGeometry.editorGap) ?? "")")
    check(current.count == items.count, "arrastar não perde botões (\(name))")
}

// A layout that starts with two touching buttons (global size raised): they can be dragged apart,
// never closer.
do {
    let e = env(844, 390, landscape: true, left: 47, right: 47, scale: 1.4)
    let items = ControlsDefaults.landscape
    check(anyOverlap(items, e, gap: ControlsGeometry.editorGap) != nil, "(preparo) com tamanho 1,4 o padrão em paisagem se toca")
    let aBefore = ControlsGeometry.shape(of: items.first { $0.kind == .a }!, env: e).center
    let bCenter = ControlsGeometry.shape(of: items.first { $0.kind == .b }!, env: e).center
    // Dragging A toward B is refused...
    let closer = ControlsEditing.moved(.a, to: CGPoint(x: (aBefore.x + bCenter.x) / 2, y: (aBefore.y + bCenter.y) / 2), in: items, env: e)
    check(closer == items, "arrastar um botão que já encosta para mais perto do vizinho é bloqueado")
    // ...dragging it away works.
    let away = ControlsEditing.moved(.a, to: CGPoint(x: aBefore.x + 30, y: aBefore.y - 30), in: items, env: e)
    check(away != items, "dá para arrastar para longe de um vizinho que já encostava")
}

// MARK: - Resizing

for (name, e) in portraitAreas + landscapeAreas {
    let items = e.landscape ? ControlsDefaults.landscape : ControlsDefaults.portrait
    let smaller = ControlsEditing.rescaled(.a, to: 0.5, in: items, env: e)
    check(smaller.first { $0.kind == .a }!.scale == 0.5, "diminuir o A até 0,5 (\(name))")
    check(anyOverlap(smaller, e, gap: ControlsGeometry.editorGap) == nil, "diminuir não cria sobreposição (\(name))")

    let bigger = ControlsEditing.rescaled(.a, to: 2.0, in: items, env: e)
    let s = bigger.first { $0.kind == .a }!.scale
    check(s >= 1.0 && s <= 2.0, "aumentar o A fica entre 1 e 2 (\(name)): \(s)")
    check(anyOverlap(bigger, e, gap: ControlsGeometry.editorGap) == nil, "aumentar o A para no limite (\(name)): \(anyOverlap(bigger, e, gap: ControlsGeometry.editorGap) ?? "")")
    check(allInside(bigger, e), "A aumentado continua dentro (\(name))")

    let clamped = ControlsEditing.rescaled(.dpad, to: 99, in: items, env: e)
    check(clamped.first { $0.kind == .dpad }!.scale <= 2.0, "tamanho máximo é 2 (\(name))")
    let tiny = ControlsEditing.rescaled(.dpad, to: -3, in: items, env: e)
    check(tiny.first { $0.kind == .dpad }!.scale >= 0.5, "tamanho mínimo é 0,5 (\(name))")
    let nan = ControlsEditing.rescaled(.dpad, to: Double.nan, in: items, env: e)
    check(nan.first { $0.kind == .dpad }!.scale.isFinite, "tamanho NaN não passa (\(name))")
}

// MARK: - Adding and removing

for (name, e) in portraitAreas + landscapeAreas {
    var items = e.landscape ? ControlsDefaults.landscape : ControlsDefaults.portrait
    var added: [String] = []
    var missed: [String] = []
    for kind in ControlsEditing.missingKinds(in: items) {
        if let next = ControlsEditing.adding(kind, to: items, env: e) {
            items = next
            added.append(kind.rawValue)
        } else {
            missed.append(kind.rawValue)
        }
    }
    check(anyOverlap(items, e, gap: ControlsGeometry.editorGap) == nil, "adicionar tudo não cria sobreposição (\(name)): \(anyOverlap(items, e, gap: ControlsGeometry.editorGap) ?? "")")
    check(allInside(items, e), "adicionar tudo mantém dentro da área (\(name))")
    check(Set(items.map { $0.kind }).count == items.count, "sem botões repetidos (\(name))")
    // The common extras must fit on every screen.
    for must in [ControlKind.menu, .fastForward, .quickSave, .quickLoad] {
        check(items.contains { $0.kind == must }, "\(must.rawValue) cabe no layout original (\(name)); não coube: \(missed)")
    }
    print("  \(name): couberam \(added.count) extras; sem espaço: \(missed.isEmpty ? "nenhum" : missed.joined(separator: ", "))")

    // Adding something that is already there does nothing.
    check(ControlsEditing.adding(.dpad, to: items, env: e) == nil, "não adiciona duas vezes (\(name))")
    // Removing and adding again works.
    let removed = ControlsEditing.removing(.menu, from: items)
    check(!removed.contains { $0.kind == .menu }, "remover tira o botão (\(name))")
    check(ControlsEditing.adding(.menu, to: removed, env: e) != nil, "dá para adicionar de novo depois de remover (\(name))")
}

// A full area has no room: adding says so instead of overlapping.
do {
    let e = env(390, 457, landscape: false)
    var crowded = ControlsDefaults.portrait
    crowded = ControlsEditing.rescaled(.dpad, to: 2, in: crowded, env: e)
    var results = 0
    for kind in ControlsEditing.missingKinds(in: crowded) {
        if let next = ControlsEditing.adding(kind, to: crowded, env: e) {
            crowded = next
            results += 1
        }
    }
    check(anyOverlap(crowded, e, gap: ControlsGeometry.editorGap) == nil, "área apertada não gera sobreposição: \(anyOverlap(crowded, e, gap: ControlsGeometry.editorGap) ?? "")")
}

// MARK: - Sanitizing and files

do {
    let messy = [
        ControlItem(.a, x: -3, y: 9, scale: 99),
        ControlItem(.a, x: 0.5, y: 0.5),                 // repeated
        ControlItem(.b, x: Double.nan, y: 0.5),          // not a number
        ControlItem(.l, x: 0.2, y: 0.2, scale: Double.infinity),
    ]
    let clean = ControlItem.sanitize(messy)
    check(clean.count == 2, "sanitize deixa 2 botões: \(clean.count)")
    check(clean[0].x == 0 && clean[0].y == 1 && clean[0].scale == 2, "sanitize puxa para a faixa válida")
    check(clean[1].kind == .l && clean[1].scale == 1, "sanitize troca escala inválida por 1")
}

do {
    // A file with a button this version does not know, a missing scale and no name.
    let json = """
    {"id":"11111111-2222-3333-4444-555555555555","portrait":[{"kind":"dpad","x":0.3,"y":0.5},{"kind":"hologram","x":0.5,"y":0.5,"scale":1},{"kind":"a","x":0.8,"y":0.4,"scale":1.5}],"landscape":[]}
    """
    let decoded = try? JSONDecoder().decode(LayoutPreset.self, from: Data(json.utf8))
    check(decoded != nil, "arquivo com botão desconhecido ainda abre")
    if let p = decoded {
        check(p.portrait.count == 2, "botão desconhecido é ignorado: \(p.portrait.count)")
        check(p.portrait[0].scale == 1, "escala ausente vira 1")
        check(p.showTopBar, "showTopBar ausente vira verdadeiro")
        check(p.sanitized().name == "Layout", "nome ausente vira 'Layout'")
    }
    let notJSON = try? JSONDecoder().decode(LayoutPreset.self, from: Data("lixo".utf8))
    check(notJSON == nil, "texto qualquer não vira layout")
}

do {
    var hidden = LayoutPreset(name: "Sem barra", showTopBar: false,
                              portrait: [ControlItem(.dpad, x: 0.3, y: 0.5)], landscape: [])
    check(hidden.topBarVisible(landscape: false), "sem botão Menu, a barra do topo aparece mesmo desligada")
    let fixed = hidden.sanitized()
    check(fixed.portrait.contains { $0.kind == .menu } && fixed.landscape.contains { $0.kind == .menu }, "sanitized garante o botão Menu quando a barra está desligada")
    check(!fixed.topBarVisible(landscape: true), "com Menu próprio, a barra pode ficar escondida")
    hidden.showTopBar = true
    check(hidden.topBarVisible(landscape: true), "barra ligada sempre aparece")

    let data = try! JSONEncoder().encode(LayoutPreset.builtIn)
    let back = try! JSONDecoder().decode(LayoutPreset.self, from: data)
    check(back == LayoutPreset.builtIn, "ida e volta em JSON do layout original")
}

// MARK: - The repository (files)

func tempDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("layout-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

do {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let repo = LayoutRepository(directory: dir)
    check(repo.presets.isEmpty, "repositório novo está vazio")
    check(repo.active(forGame: "FireRed").scope == .original, "sem escolhas, usa o original")

    var mine = LayoutPreset.builtIn
    mine.portrait = ControlsEditing.adding(.quickSave, to: mine.portrait, env: env(390, 457, landscape: false)) ?? mine.portrait
    guard let created = repo.create(name: "Meu layout", from: mine) else { fatalError("não criou") }
    check(created.id != LayoutPreset.builtInID, "layout novo tem id próprio")
    check(created.name == "Meu layout", "nome mantido")
    check(created.portrait.contains { $0.kind == .quickSave }, "layout criado guarda os botões")
    check(FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(created.id.uuidString).json").path), "layout é um arquivo JSON")

    // Names are unique, also against the original.
    let second = repo.create(name: "Meu layout", from: mine)!
    check(second.name == "Meu layout 2", "nome repetido recebe número: \(second.name)")
    check(repo.create(name: "Original", from: mine)!.name == "Original 2", "não repete o nome do original")
    check(repo.create(name: "   ", from: mine)!.name == "Layout", "nome vazio vira 'Layout'")

    // Choices
    repo.setDefault(created.id)
    check(repo.active(forGame: "FireRed").preset.id == created.id && repo.active(forGame: "FireRed").scope == .everyGame, "padrão vale para todos os jogos")
    repo.setLayout(second.id, forGame: "FireRed")
    check(repo.active(forGame: "FireRed").preset.id == second.id && repo.active(forGame: "FireRed").scope == .game, "jogo com layout próprio")
    check(repo.active(forGame: "Emerald").preset.id == created.id, "outro jogo continua no padrão")
    repo.setLayout(LayoutPreset.builtInID, forGame: "Emerald")
    check(repo.active(forGame: "Emerald").preset.isBuiltIn && repo.active(forGame: "Emerald").scope == .game, "um jogo pode usar o original mesmo com padrão personalizado")

    // Everything survives a restart.
    let again = LayoutRepository(directory: dir)
    check(again.presets.count == repo.presets.count, "layouts voltam depois de reabrir")
    check(again.choices == repo.choices, "escolhas voltam depois de reabrir")
    check(again.active(forGame: "FireRed").preset.id == second.id, "escolha por jogo volta")

    // Saving changes; the original cannot be changed.
    var edited = again.preset(withID: created.id)!
    edited.landscape = []
    check(again.save(edited), "salvar layout existente")
    check(LayoutRepository(directory: dir).preset(withID: created.id)!.landscape.isEmpty, "alteração gravada em arquivo")
    check(!again.save(LayoutPreset.builtIn), "o original não pode ser gravado")
    var ghost = edited; ghost.id = UUID()
    check(!again.save(ghost), "salvar layout que não existe não cria nada")

    // Rename / duplicate
    check(again.rename(created.id, to: "Renomeado"), "renomear")
    check(again.preset(withID: created.id)!.name == "Renomeado", "nome novo")
    let copy = again.duplicate(created.id)!
    check(copy.name == "Renomeado (cópia)" && copy.id != created.id, "duplicar: \(copy.name)")

    // Deleting a layout sends the games that used it back.
    again.delete(second.id)
    check(again.preset(withID: second.id) == nil, "layout apagado some")
    check(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(second.id.uuidString).json").path), "arquivo do layout apagado some")
    check(again.active(forGame: "FireRed").preset.id == created.id, "jogo volta ao padrão quando o layout dele é apagado")
    again.delete(LayoutPreset.builtInID)
    check(again.allPresets.first!.isBuiltIn, "o original não pode ser apagado")
    again.delete(created.id)
    check(again.choices.defaultID == nil, "padrão apagado volta para o original")
    check(again.active(forGame: "FireRed").scope == .original, "sem padrão, volta para o original")

    again.setDefault(copy.id)
    again.useOriginalEverywhere()
    check(again.choices == LayoutRepository.Choices(), "voltar ao original em todo lugar limpa as escolhas")
    check(again.presets.contains { $0.id == copy.id }, "voltar ao original não apaga os layouts")
}

// A damaged file never takes the others down and is never deleted.
do {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let repo = LayoutRepository(directory: dir)
    let good = repo.create(name: "Bom", from: LayoutPreset.builtIn)!
    let badURL = dir.appendingPathComponent("quebrado.json")
    try? "isto não é json".write(to: badURL, atomically: true, encoding: .utf8)
    try? Data("{\"defaultID\": \"nao-e-uuid\"}".utf8).write(to: dir.appendingPathComponent("choices.json"))
    let reopened = LayoutRepository(directory: dir)
    check(reopened.presets.map { $0.id } == [good.id], "arquivo quebrado é ignorado")
    check(FileManager.default.fileExists(atPath: badURL.path), "arquivo quebrado não é apagado")
    check(reopened.choices == LayoutRepository.Choices(), "choices.json quebrado vira escolhas vazias")

    // A copy of the original on disk is ignored.
    var fake = LayoutPreset.builtIn
    fake.name = "Falso"
    fake.portrait = []
    try? JSONEncoder().encode(fake).write(to: dir.appendingPathComponent("\(LayoutPreset.builtInID.uuidString).json"))
    check(LayoutRepository(directory: dir).presets.count == 1, "cópia do original no disco é ignorada")

    // A choice that points to a missing layout is cleaned.
    let ghostID = UUID()
    let bad = LayoutRepository.Choices(defaultID: ghostID, perGame: ["Jogo": ghostID])
    try? JSONEncoder().encode(bad).write(to: dir.appendingPathComponent("choices.json"))
    let cleaned = LayoutRepository(directory: dir)
    check(cleaned.choices.defaultID == nil && cleaned.choices.perGame.isEmpty, "escolhas órfãs são limpas")
}

// MARK: - Quick save / load slots

do {
    let t0 = Date(timeIntervalSince1970: 1_000)
    func at(_ n: Double) -> Date { return t0.addingTimeInterval(n) }

    // Fixed
    check(QuickSlots.saveSlot(rotating: false, fixedSlot: 4, poolSize: 3, existing: [:]) == 4, "slot fixo")
    check(QuickSlots.saveSlot(rotating: false, fixedSlot: 99, poolSize: 3, existing: [:]) == 10, "slot fixo acima de 10 vira 10")
    check(QuickSlots.saveSlot(rotating: false, fixedSlot: -5, poolSize: 3, existing: [:]) == 1, "slot fixo abaixo de 1 vira 1")

    // Rotating
    check(QuickSlots.saveSlot(rotating: true, fixedSlot: 9, poolSize: 3, existing: [:]) == 1, "rotativo começa no slot 1")
    check(QuickSlots.saveSlot(rotating: true, fixedSlot: 9, poolSize: 3, existing: [1: at(1)]) == 2, "rotativo usa o próximo vazio")
    check(QuickSlots.saveSlot(rotating: true, fixedSlot: 9, poolSize: 3, existing: [1: at(1), 3: at(3)]) == 2, "rotativo preenche buraco")
    check(QuickSlots.saveSlot(rotating: true, fixedSlot: 9, poolSize: 3, existing: [1: at(5), 2: at(2), 3: at(9)]) == 2, "tudo cheio: sobrescreve o mais antigo")
    check(QuickSlots.saveSlot(rotating: true, fixedSlot: 9, poolSize: 3, existing: [1: at(5), 2: at(6), 3: at(7), 4: at(0)]) == 1, "slots fora do grupo nunca são tocados")
    check(QuickSlots.saveSlot(rotating: true, fixedSlot: 9, poolSize: 1, existing: [1: at(1)]) == 2, "grupo mínimo é 2 slots")
    check(QuickSlots.saveSlot(rotating: true, fixedSlot: 9, poolSize: 50, existing: Dictionary(uniqueKeysWithValues: (1...10).map { ($0, at(Double($0))) })) == 1, "grupo máximo é 10 slots")
    // Round robin over a few saves
    var used: [Int: Date] = [:]
    var order: [Int] = []
    for n in 0..<7 {
        let slot = QuickSlots.saveSlot(rotating: true, fixedSlot: 1, poolSize: 3, existing: used)
        order.append(slot)
        used[slot] = at(Double(n + 10))
    }
    check(order == [1, 2, 3, 1, 2, 3, 1], "rodízio 1,2,3,1,2,3,1: \(order)")

    // Load
    check(QuickSlots.loadSlot(mostRecent: false, fixedSlot: 2, existing: [2: at(1)]) == 2, "carrega o slot fixo")
    check(QuickSlots.loadSlot(mostRecent: false, fixedSlot: 2, existing: [1: at(1)]) == nil, "slot fixo vazio: nada para carregar")
    check(QuickSlots.loadSlot(mostRecent: true, fixedSlot: 2, existing: [1: at(1), 7: at(50), 3: at(20)]) == 7, "carrega o mais recente")
    check(QuickSlots.loadSlot(mostRecent: true, fixedSlot: 2, existing: [:]) == nil, "sem estados: nada para carregar")
    check(QuickSlots.loadSlot(mostRecent: true, fixedSlot: 2, existing: [4: at(5), 6: at(5)]) == 4, "empate: o menor slot")
}

// MARK: - Controller mapping

do {
    let std = ControllerMapping.standard
    let r1 = std.resolve([.b])
    check(r1.keys == Key.a, "botão da direita = A")
    check(std.resolve([.a]).keys == Key.b, "botão de baixo = B")
    check(std.resolve([.dpadUp, .dpadRight]).keys == (Key.up | Key.right), "diagonal")
    check(std.resolve([.stickLeft]).keys == Key.left, "analógico esquerda")
    check(std.resolve([.y]).actions == [.fastForward], "Y = avanço rápido")
    check(std.resolve([.home]).actions == [.menu], "Home = menu")
    check(std.resolve([.l3]).keys == 0 && std.resolve([.l3]).actions.isEmpty, "botão sem função não faz nada")

    var m = ControllerMapping.standard
    m.learn(.x, for: .a)
    check(m.buttons(for: .a) == [.x], "aprender: só um botão para A")
    check(m.action(for: .b) == nil, "o botão antigo de A ficou livre")
    check(m.resolve([.x]).keys == Key.a, "X agora é A")
    m.learn(.x, for: .turboB)
    check(m.buttons(for: .a).isEmpty && m.action(for: .x) == .turboB, "um botão nunca faz duas coisas")
    check(m.resolve([.x]).turbo == Key.b && m.resolve([.x]).keys == 0, "turbo B vai em turbo, não em keys")
    m.clear(.turboB)
    check(m.action(for: .x) == nil, "limpar ação")

    // Saving and loading
    let data = ControllerMapping.standard.encoded()
    check(ControllerMapping.decode(data) == ControllerMapping.standard, "salvar e carregar mantém tudo")
    check(ControllerMapping.decode(nil) == ControllerMapping.standard, "sem arquivo: padrão")
    check(ControllerMapping.decode(Data("lixo".utf8)) == ControllerMapping.standard, "arquivo quebrado: padrão")
    let future = Data("{\"entries\":[{\"button\":\"a\",\"action\":\"b\"},{\"button\":\"zzz\",\"action\":\"a\"},{\"button\":\"x\",\"action\":\"voar\"}]}".utf8)
    let loaded = ControllerMapping.decode(future)
    check(loaded.action(for: .a) == .b && loaded.action(for: .x) == nil, "nomes desconhecidos são ignorados")
    for action in ControllerAction.allCases {
        check(!std.buttons(for: action).isEmpty || action == .turboA || action == .turboB || action == .quickSave || action == .quickLoad || action == .softReset, "padrão cobre \(action.rawValue)")
    }
}

// MARK: - Save operations (copy, promote, trash)

do {
    let fm = FileManager.default
    func makeDirs() -> SaveDirs {
        let root = fm.temporaryDirectory.appendingPathComponent("saveops-\(UUID().uuidString)", isDirectory: true)
        let d = SaveDirs(saves: root.appendingPathComponent("Saves"), states: root.appendingPathComponent("States"),
                         backups: root.appendingPathComponent("Backups"), trash: root.appendingPathComponent("Apagados"))
        for u in [d.saves, d.states, d.backups, d.trash] { try? fm.createDirectory(at: u, withIntermediateDirectories: true) }
        return d
    }
    func write(_ text: String, _ url: URL) {
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }
    func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) } }
    /// Builds a save unit with a recognisable content.
    func makeUnit(_ d: SaveDirs, _ base: String, tag: String) {
        write("sav-\(tag)", d.savePath(base))
        write("state1-\(tag)", d.statesPath(base).appendingPathComponent("slot1.ss"))
        write("auto-\(tag)", d.statesPath(base).appendingPathComponent("auto.ss"))
        write("sig-\(tag)", d.statesPath(base).appendingPathComponent("auto.sig"))
        write("bk-\(tag)", d.backupsPath(base).appendingPathComponent("a.sav"))
    }

    // copyProgress
    do {
        let d = makeDirs()
        makeUnit(d, "Rom", tag: "main"); makeUnit(d, "Rom - B", tag: "b")
        var backedUp: [URL] = []
        try SaveOps.copyProgress(d, source: d.savePath("Rom"), destBase: "Rom - B", beforeOverwrite: { backedUp.append($0) })
        check(read(d.savePath("Rom - B")) == "sav-main", "copiar: destino recebe o conteúdo")
        check(read(d.savePath("Rom")) == "sav-main", "copiar: origem intacta")
        check(backedUp == [d.savePath("Rom - B")], "copiar: avisou antes de sobrescrever")
        check(read(d.statesPath("Rom - B").appendingPathComponent("slot1.ss")) == "state1-b", "copiar: estados do destino ficam")
        check(!SaveOps.exists(d.statesPath("Rom - B").appendingPathComponent("auto.ss")), "copiar: retomada do destino descartada")
        check(!SaveOps.exists(d.statesPath("Rom - B").appendingPathComponent("auto.sig")), "copiar: assinatura descartada")
        check(SaveOps.exists(d.statesPath("Rom").appendingPathComponent("auto.ss")), "copiar: retomada da origem fica")

        var threw: SaveOpsError?
        do { try SaveOps.copyProgress(d, source: d.savePath("Rom"), destBase: "Rom", beforeOverwrite: { _ in }) } catch { threw = error as? SaveOpsError }
        check(threw == .sameSave, "copiar: mesmo save é recusado")
        threw = nil
        do { try SaveOps.copyProgress(d, source: d.savePath("Nada"), destBase: "Rom - B", beforeOverwrite: { _ in }) } catch { threw = error as? SaveOpsError }
        check(threw == .emptySource, "copiar: origem inexistente é recusada")
        write("", d.savePath("Vazio"))
        threw = nil
        do { try SaveOps.copyProgress(d, source: d.savePath("Vazio"), destBase: "Rom - B", beforeOverwrite: { _ in }) } catch { threw = error as? SaveOpsError }
        check(threw == .emptySource && read(d.savePath("Rom - B")) == "sav-main", "copiar: origem vazia não apaga o destino")
        // destination without a .sav yet: no backup callback
        var called = false
        try SaveOps.copyProgress(d, source: d.savePath("Rom"), destBase: "Rom - Novo", beforeOverwrite: { _ in called = true })
        check(!called && read(d.savePath("Rom - Novo")) == "sav-main", "copiar para destino novo")
    } catch { check(false, "copyProgress lançou: \(error)") }

    // promote
    do {
        let d = makeDirs()
        makeUnit(d, "Rom", tag: "main"); makeUnit(d, "Rom - B", tag: "b")
        try SaveOps.promote(d, mainBase: "Rom", secondaryBase: "Rom - B", newBase: "Rom - Antigo")
        check(read(d.savePath("Rom")) == "sav-b", "promover: B virou principal")
        check(read(d.savePath("Rom - Antigo")) == "sav-main", "promover: principal virou Antigo")
        check(read(d.statesPath("Rom").appendingPathComponent("slot1.ss")) == "state1-b", "promover: estados acompanham")
        check(read(d.statesPath("Rom - Antigo").appendingPathComponent("slot1.ss")) == "state1-main", "promover: estados do antigo acompanham")
        check(read(d.backupsPath("Rom").appendingPathComponent("a.sav")) == "bk-b", "promover: backups acompanham")
        check(read(d.backupsPath("Rom - Antigo").appendingPathComponent("a.sav")) == "bk-main", "promover: backups do antigo acompanham")
        check(!SaveOps.unitExists(d, "Rom - B"), "promover: o nome B some")
        check(!SaveOps.unitExists(d, "Rom - __troca__"), "promover: nada temporário sobra")
    } catch { check(false, "promote lançou: \(error)") }

    do { // same name for the old main as the promoted one's name
        let d = makeDirs()
        makeUnit(d, "Rom", tag: "main"); makeUnit(d, "Rom - B", tag: "b")
        try SaveOps.promote(d, mainBase: "Rom", secondaryBase: "Rom - B", newBase: "Rom - B")
        check(read(d.savePath("Rom")) == "sav-b" && read(d.savePath("Rom - B")) == "sav-main", "promover: troca com o mesmo nome")
    } catch { check(false, "promote (mesmo nome) lançou: \(error)") }

    do { // main has no files at all
        let d = makeDirs()
        makeUnit(d, "Rom - B", tag: "b")
        try SaveOps.promote(d, mainBase: "Rom", secondaryBase: "Rom - B", newBase: "Rom - Antigo")
        check(read(d.savePath("Rom")) == "sav-b" && !SaveOps.unitExists(d, "Rom - Antigo"), "promover: principal vazio")
    } catch { check(false, "promote (principal vazio) lançou: \(error)") }

    do { // a stale unit under the new name blocks the swap and changes nothing
        let d = makeDirs()
        makeUnit(d, "Rom", tag: "main"); makeUnit(d, "Rom - B", tag: "b"); makeUnit(d, "Rom - Velho", tag: "velho")
        var threw: SaveOpsError?
        do { try SaveOps.promote(d, mainBase: "Rom", secondaryBase: "Rom - B", newBase: "Rom - Velho") } catch { threw = error as? SaveOpsError }
        check(threw == .destinationBusy, "promover: nome ocupado é recusado")
        check(read(d.savePath("Rom")) == "sav-main" && read(d.savePath("Rom - B")) == "sav-b" && read(d.savePath("Rom - Velho")) == "sav-velho", "promover: recusa não mexe em nada")
    }

    // trash
    do {
        let d = makeDirs()
        makeUnit(d, "Rom - B", tag: "b")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let id = try SaveOps.moveToTrash(d, base: "Rom - B", gameStem: "Rom", gameTitle: "Meu Jogo", profile: "B", reason: "apagar", now: t0)
        check(id != nil, "lixeira: criou entrada")
        check(!SaveOps.unitExists(d, "Rom - B"), "lixeira: originais saíram")
        let entries = SaveOps.trashEntries(d, gameStem: "Rom")
        check(entries.count == 1 && entries[0].profile == "B" && entries[0].gameTitle == "Meu Jogo" && entries[0].hasSave && entries[0].stateCount == 1 && entries[0].deletedAt == t0 && entries[0].bytes > 0, "lixeira: entrada descreve o save")
        check(SaveOps.trashEntries(d, gameStem: "Outro").isEmpty, "lixeira: filtro por jogo")
        let nothing = try SaveOps.moveToTrash(d, base: "Rom - Nada", gameStem: "Rom", gameTitle: "Meu Jogo", profile: "Nada", reason: "x")
        check(nothing == nil, "lixeira: save vazio não vira entrada")

        // restore into a busy name is refused, into a free one works
        makeUnit(d, "Rom - Ocupado", tag: "o")
        var threw: SaveOpsError?
        do { try SaveOps.restore(d, entryID: entries[0].id, toBase: "Rom - Ocupado") } catch { threw = error as? SaveOpsError }
        check(threw == .destinationBusy && SaveOps.trashEntries(d).count == 1, "restaurar: nome ocupado recusado, lixeira intacta")
        try SaveOps.restore(d, entryID: entries[0].id, toBase: "Rom - Volta")
        check(read(d.savePath("Rom - Volta")) == "sav-b" && read(d.statesPath("Rom - Volta").appendingPathComponent("slot1.ss")) == "state1-b" && read(d.backupsPath("Rom - Volta").appendingPathComponent("a.sav")) == "bk-b", "restaurar: tudo volta")
        check(SaveOps.trashEntries(d).isEmpty, "restaurar: entrada some da lixeira")

        // purge
        makeUnit(d, "Rom - Velho", tag: "v"); makeUnit(d, "Rom - Novo", tag: "n")
        _ = try SaveOps.moveToTrash(d, base: "Rom - Velho", gameStem: "Rom", gameTitle: "J", profile: "Velho", reason: "x", now: t0)
        _ = try SaveOps.moveToTrash(d, base: "Rom - Novo", gameStem: "Rom", gameTitle: "J", profile: "Novo", reason: "x", now: t0.addingTimeInterval(20 * 86_400))
        let removed = SaveOps.purgeExpired(d, now: t0.addingTimeInterval(31 * 86_400))
        let left = SaveOps.trashEntries(d)
        check(removed == 1 && left.count == 1 && left[0].profile == "Novo", "limpeza: só o que passou de 30 dias")
        SaveOps.deleteEntry(d, entryID: left[0].id)
        check(SaveOps.trashEntries(d).isEmpty, "apagar entrada da lixeira")
    } catch { check(false, "lixeira lançou: \(error)") }

    // names
    check(SaveOps.uniqueName(wanted: "  ", fallback: "Save anterior", isFree: { _ in true }) == "Save anterior", "nome automático quando vazio")
    check(SaveOps.uniqueName(wanted: "", fallback: "Save anterior", isFree: { $0 != "Save anterior" }) == "Save anterior 2", "nome automático único")
    check(SaveOps.uniqueName(wanted: "", fallback: "Save anterior", isFree: { !["Save anterior", "Save anterior 2"].contains($0) }) == "Save anterior 3", "nome automático 3")
    check(SaveOps.uniqueName(wanted: "Meu/Save", fallback: "x", isFree: { _ in true }) == "Meu-Save", "nome é higienizado")
}

// MARK: - Library search / sort / favorites and cover crop

do {
    func row(_ title: String, played: Double? = nil, added: Double = 0, size: Int64 = 0, fav: Bool = false, extra: [String] = []) -> LibraryRow {
        return LibraryRow(id: UUID(), title: title, extraSearchText: extra, lastPlayed: played.map { Date(timeIntervalSince1970: $0) },
                          addedAt: Date(timeIntervalSince1970: added), byteSize: size, isFavorite: fav)
    }
    func titles(_ rows: [LibraryRow], _ ids: [UUID]) -> [String] {
        return ids.compactMap { id in rows.first { $0.id == id }?.title }
    }
    let rows = [
        row("Pokémon FireRed", played: 100, added: 1, size: 16_000_000, fav: true, extra: ["Pokemon FireRed Version", "BPRE"]),
        row("Zelda Minish Cap", played: 300, added: 3, size: 16_000_000, extra: ["The Legend of Zelda: The Minish Cap", "BZMP"]),
        row("advance wars", played: nil, added: 2, size: 8_000_000),
        row("Pokémon Emerald", played: 200, added: 4, size: 16_000_000, fav: true, extra: ["BPEE"]),
        row("Metroid 10", played: nil, added: 5, size: 4_000_000),
        row("Metroid 2", played: nil, added: 6, size: 4_000_000),
    ]
    func run(_ key: LibrarySortKey, reversed: Bool = false, first: Bool = false, only: Bool = false, search: String = "") -> [String] {
        return titles(rows, LibraryQuery.apply(rows, search: search, key: key, reversed: reversed, favoritesFirst: first, favoritesOnly: only))
    }

    check(run(.lastPlayed) == ["Zelda Minish Cap", "Pokémon Emerald", "Pokémon FireRed", "advance wars", "Metroid 2", "Metroid 10"], "ordem: último jogado, nunca jogados por nome")
    check(run(.lastPlayed, reversed: true) == ["Pokémon FireRed", "Pokémon Emerald", "Zelda Minish Cap", "advance wars", "Metroid 2", "Metroid 10"], "seta: mais antigo primeiro, nunca jogados continuam no fim")
    check(run(.title) == ["advance wars", "Metroid 2", "Metroid 10", "Pokémon Emerald", "Pokémon FireRed", "Zelda Minish Cap"], "ordem A–Z (sem diferenciar maiúscula, números em ordem)")
    check(run(.title, reversed: true) == ["Zelda Minish Cap", "Pokémon FireRed", "Pokémon Emerald", "Metroid 10", "Metroid 2", "advance wars"], "seta: Z–A")
    check(run(.recentlyAdded).first == "Metroid 2" && run(.recentlyAdded).last == "Pokémon FireRed", "ordem: adicionados recentemente")
    check(run(.recentlyAdded, reversed: true).first == "Pokémon FireRed" && run(.recentlyAdded, reversed: true).last == "Metroid 2", "seta: adicionado há mais tempo primeiro")
    check(run(.size).first == "Pokémon Emerald" && run(.size).last == "Metroid 10", "ordem: maior primeiro (empate por nome)")
    check(run(.size, reversed: true).first == "Metroid 2" && run(.size, reversed: true).last == "Zelda Minish Cap", "seta: menor primeiro (empate por nome)")
    check(run(.size, reversed: true) == ["Metroid 2", "Metroid 10", "advance wars", "Pokémon Emerald", "Pokémon FireRed", "Zelda Minish Cap"], "seta: tamanho completo")
    check(run(.title, reversed: true, first: true).prefix(2) == ["Pokémon FireRed", "Pokémon Emerald"], "favoritos primeiro também com a seta")
    check(run(.title, first: true).prefix(2) == ["Pokémon Emerald", "Pokémon FireRed"], "favoritos primeiro")
    check(run(.title, first: true).dropFirst(2).first == "advance wars", "depois dos favoritos, o resto na ordem escolhida")
    check(run(.title, only: true) == ["Pokémon Emerald", "Pokémon FireRed"], "só favoritos")
    check(run(.title, search: "pokemon") == ["Pokémon Emerald", "Pokémon FireRed"], "busca sem acento e sem maiúscula")
    check(run(.title, search: "POKÉMON fire") == ["Pokémon FireRed"], "busca com várias palavras")
    check(run(.title, search: "legend zelda") == ["Zelda Minish Cap"], "busca no nome conhecido do jogo")
    check(run(.title, search: "bpee") == ["Pokémon Emerald"], "busca pelo código do cartucho")
    check(run(.title, search: "   ").count == 6, "busca só com espaços mostra tudo")
    check(run(.title, search: "xyz").isEmpty, "busca sem resultado")
    check(run(.title, only: true, search: "pokemon").count == 2 && run(.title, only: true, search: "zelda").isEmpty, "busca junto com só favoritos")
    let dup = [row("Jogo", added: 2), row("Jogo", added: 1)]
    let order1 = LibraryQuery.apply(dup, search: "", key: .title, reversed: false, favoritesFirst: false, favoritesOnly: false)
    let order2 = LibraryQuery.apply(dup.reversed(), search: "", key: .title, reversed: false, favoritesFirst: false, favoritesOnly: false)
    check(order1 == order2, "mesmo nome: ordem estável")

    // Direction arrow and saved choice from the previous version
    check(LibrarySortKey.title.isAscending(reversed: false) && !LibrarySortKey.title.isAscending(reversed: true), "seta: nome sobe em A–Z")
    check(!LibrarySortKey.size.isAscending(reversed: false) && LibrarySortKey.size.isAscending(reversed: true), "seta: tamanho desce em maior primeiro")
    check(LibrarySortKey.title.directionText(reversed: true) == "Z–A" && LibrarySortKey.size.directionText(reversed: false) == "maior primeiro", "texto da direção")
    check(LibrarySortKey.migrate(legacy: "titleDescending")?.key == .title && LibrarySortKey.migrate(legacy: "titleDescending")?.reversed == true, "migração: Z–A")
    check(LibrarySortKey.migrate(legacy: "sizeAscending")?.key == .size && LibrarySortKey.migrate(legacy: "sizeAscending")?.reversed == true, "migração: menor primeiro")
    check(LibrarySortKey.migrate(legacy: "recentlyAdded")?.reversed == false && LibrarySortKey.migrate(legacy: "lastPlayed")?.key == .lastPlayed, "migração: padrões")
    check(LibrarySortKey.migrate(legacy: "lixo") == nil, "migração: valor desconhecido")

    // Cover crop
    let w = 300.0, h = 200.0
    check(CoverCrop.windowSize(width: 300) == (300, 200), "janela 3:2")
    check(abs(CoverCrop.baseScale(imageWidth: 3000, imageHeight: 2000, windowWidth: w, windowHeight: h) - 0.1) < 1e-9, "base: foto 3:2")
    check(abs(CoverCrop.baseScale(imageWidth: 1000, imageHeight: 2000, windowWidth: w, windowHeight: h) - 0.3) < 1e-9, "base: foto em pé cobre a largura")
    check(abs(CoverCrop.baseScale(imageWidth: 4000, imageHeight: 1000, windowWidth: w, windowHeight: h) - 0.2) < 1e-9, "base: foto larga cobre a altura")
    check(CoverCrop.clampZoom(0.2) == 1 && CoverCrop.clampZoom(99) == CoverCrop.maxZoom, "zoom limitado")
    let c0 = CoverCrop.clampOffset((50, 50), imageWidth: 3000, imageHeight: 2000, windowWidth: w, windowHeight: h, zoom: 1)
    check(c0.x == 0 && c0.y == 0, "foto 3:2 sem zoom não anda")
    let c1 = CoverCrop.clampOffset((500, -500), imageWidth: 1000, imageHeight: 2000, windowWidth: w, windowHeight: h, zoom: 1)
    check(c1.x == 0 && abs(c1.y + 200) < 1e-9, "foto em pé só anda na vertical, até a borda")
    let c2 = CoverCrop.clampOffset((500, 500), imageWidth: 3000, imageHeight: 2000, windowWidth: w, windowHeight: h, zoom: 2)
    check(abs(c2.x - 150) < 1e-9 && abs(c2.y - 100) < 1e-9, "com zoom 2 anda até metade da sobra")
    let r0 = CoverCrop.drawRect(imageWidth: 3000, imageHeight: 2000, windowWidth: w, windowHeight: h, zoom: 1, offset: (0, 0))
    check(abs(r0.x) < 1e-9 && abs(r0.y) < 1e-9 && abs(r0.width - 720) < 1e-9 && abs(r0.height - 480) < 1e-9, "desenho: foto 3:2 preenche a capa")
    let r1 = CoverCrop.drawRect(imageWidth: 1000, imageHeight: 2000, windowWidth: w, windowHeight: h, zoom: 1, offset: (0, 0))
    check(abs(r1.width - 720) < 1e-9 && abs(r1.height - 1440) < 1e-9 && abs(r1.y + 480) < 1e-9, "desenho: foto em pé, centro da foto no centro")
    // Whatever the offset, the picture always covers the whole 720x480 output.
    var covers = true
    for zoom in [1.0, 1.7, 3.0, 5.0, 9.0] {
        for dx in [-1000.0, -10.0, 0, 10, 1000] {
            for dy in [-1000.0, -10.0, 0, 10, 1000] {
                for size in [(3000.0, 2000.0), (1000.0, 2000.0), (4000.0, 1000.0), (640.0, 480.0)] {
                    let r = CoverCrop.drawRect(imageWidth: size.0, imageHeight: size.1, windowWidth: w, windowHeight: h, zoom: zoom, offset: (dx, dy))
                    if r.x > 1e-6 || r.y > 1e-6 || r.x + r.width < 720 - 1e-6 || r.y + r.height < 480 - 1e-6 { covers = false }
                }
            }
        }
    }
    check(covers, "a foto sempre cobre a capa inteira, sem faixa vazia")
}

// MARK: - Analog stick

do {
    func dirs(_ angle: Double, _ length: Double = 1) -> (Double, Double) {
        let r = angle * Double.pi / 180
        return (cos(r) * length, sin(r) * length)
    }
    let four = AnalogConfig(mode: .fourWay, deadzone: 0.35)
    let eight = AnalogConfig(mode: .eightWay, deadzone: 0.35)
    func run(_ angle: Double, _ config: AnalogConfig, _ previous: StickDirections = [], length: Double = 1) -> StickDirections {
        let (x, y) = dirs(angle, length)
        return AnalogStick.process(x: x, y: y, previous: previous, config: config)
    }

    // 4 directions: cardinals
    check(run(0, four) == .right && run(90, four) == .up && run(180, four) == .left && run(270, four) == .down, "4 dir: pontos cardeais")
    // never two directions, at any angle, from any previous state
    var neverTwo = true
    var previous: StickDirections = []
    for angle in stride(from: 0.0, through: 720.0, by: 0.5) {
        previous = run(angle, four, previous)
        if previous.rawValue.nonzeroBitCount != 1 { neverTwo = false }
    }
    check(neverTwo, "4 dir: sempre exatamente uma direção ao girar 360°")
    // turning slowly: the direction changes only a few times (no stutter), once per quarter turn
    var changes = 0
    var last: StickDirections = []
    previous = []
    for angle in stride(from: 0.0, through: 360.0, by: 0.25) {
        previous = run(angle, four, previous)
        if previous != last { changes += 1; last = previous }
    }
    check(changes == 5, "4 dir: girar 360° troca de direção só 4 vezes (mais a primeira)")
    // jitter around the diagonal does not flip the direction
    previous = run(40, four)           // right
    var flips = 0
    for angle in [44.0, 46.0, 43.0, 47.0, 45.0, 48.0, 42.0, 49.0, 44.0] {
        let next = run(angle, four, previous)
        if next != previous { flips += 1 }
        previous = next
    }
    check(flips == 0, "4 dir: tremida na diagonal não troca a direção")
    check(run(55, four, .right) == .up, "4 dir: inclinando bem para o outro eixo, troca")
    check(run(35, four, .up) == .right, "4 dir: e volta, na outra direção")
    // dead zone and release hysteresis
    check(run(10, four, [], length: 0.3).isEmpty, "zona morta: não aperta abaixo do limite")
    check(run(10, four, [], length: 0.36) == .right, "zona morta: aperta acima do limite")
    check(run(10, four, .right, length: 0.30) == .right, "zona morta: já apertado, segura até cair bem")
    check(run(10, four, .right, length: 0.20).isEmpty, "zona morta: solta quando cai bastante")
    check(AnalogStick.process(x: 0, y: 0, previous: .up, config: four).isEmpty, "centro solta tudo")
    check(AnalogStick.process(x: 0, y: 0.8, previous: [], config: AnalogConfig(mode: .fourWay, deadzone: 0.9)) == .up, "zona morta é limitada (0,7): 0,8 aciona")
    check(AnalogStick.process(x: 0, y: 0.5, previous: [], config: AnalogConfig(mode: .fourWay, deadzone: 0.9)).isEmpty, "zona morta é limitada (0,7): 0,5 não aciona")
    check(AnalogStick.process(x: 0, y: 0.1, previous: [], config: AnalogConfig(mode: .fourWay, deadzone: 0.0)).isEmpty, "zona morta mínima (0,15)")

    // 8 directions
    check(run(0, eight) == .right && run(90, eight) == .up && run(180, eight) == .left && run(270, eight) == .down, "8 dir: cardeais")
    check(run(45, eight) == [.up, .right] && run(135, eight) == [.up, .left] && run(225, eight) == [.down, .left] && run(315, eight) == [.down, .right], "8 dir: diagonais")
    check(run(15, eight) == .right && run(75, eight) == .up, "8 dir: perto do eixo é só o eixo")
    check(run(30, eight) == [.up, .right], "8 dir: 30° já é diagonal")
    check(run(22, eight, [.up, .right]) == [.up, .right], "8 dir: já em diagonal, segura até chegar bem perto do eixo")
    check(run(15, eight, [.up, .right]) == .right, "8 dir: e solta a diagonal")
    var eightAlways = true
    var prev8: StickDirections = []
    for angle in stride(from: 0.0, through: 360.0, by: 1.0) {
        prev8 = run(angle, eight, prev8)
        if prev8.isEmpty { eightAlways = false }
    }
    check(eightAlways, "8 dir: nunca fica sem direção com o analógico empurrado")
}

// MARK: - RetroAchievements (model, pop-up queue, texts)

func raItem(_ id: Int, title: String = "T", points: Int = 5, unlocked: Bool = false, date: Double? = nil,
            progress: String = "", rarity: Double = 0, kind: AchievementKind = .standard,
            badge: String? = "https://x/b.png", locked: String? = "https://x/b_lock.png") -> AchievementItem {
    return AchievementItem(id: id, title: title, detail: "d\(id)", points: points,
                           badgeURL: badge.flatMap { URL(string: $0) }, lockedBadgeURL: locked.flatMap { URL(string: $0) },
                           progress: progress, percent: 0, rarity: rarity,
                           unlockDate: date.map { Date(timeIntervalSince1970: $0) }, unlocked: unlocked, kind: kind)
}

do {
    // result codes mirror GBAB_RA_* (gbab_ra.h)
    check(RAResult(code: 0) == .ok && RAResult(code: 1) == .credentials && RAResult(code: 2) == .unknownGame
          && RAResult(code: 3) == .aborted && RAResult(code: 4) == .other, "RAResult: códigos do C")
    check(RAResult(code: 99) == .other && RAResult(code: -1) == .other, "RAResult: código desconhecido vira 'outro'")

    // kinds and groups
    check(AchievementKind(code: 0) == .standard && AchievementKind(code: 1) == .missable
          && AchievementKind(code: 2) == .progression && AchievementKind(code: 3) == .win, "tipos de conquista")
    check(AchievementKind(code: 42) == .standard, "tipo desconhecido vira comum")
    check(AchievementKind.standard.label == nil && AchievementKind.missable.label == "Perdível"
          && AchievementKind.progression.label == "Progressão" && AchievementKind.win.label == "Vitória", "etiquetas dos tipos")
    check(AchievementGroup(code: 1) == .locked && AchievementGroup(code: 2) == .unlocked
          && AchievementGroup(code: 3) == .unsupported && AchievementGroup(code: 4) == .unofficial
          && AchievementGroup(code: 0) == .other && AchievementGroup(code: 77) == .other, "grupos do C")
    let groupsInOrder: [AchievementGroup] = [.locked, .unlocked, .unsupported, .unofficial, .other]
    check(groupsInOrder.map { $0.order } == [0, 1, 2, 3, 4], "ordem dos grupos")
    check(Set(groupsInOrder.map { $0.title }).count == 5, "cada grupo tem título próprio")

    // item helpers
    let locked = raItem(1)
    let earned = raItem(2, unlocked: true)
    check(locked.shownBadgeURL?.absoluteString == "https://x/b_lock.png", "bloqueada mostra a imagem cinza")
    check(earned.shownBadgeURL?.absoluteString == "https://x/b.png", "desbloqueada mostra a imagem colorida")
    check(raItem(3, badge: nil, locked: nil).shownBadgeURL == nil, "sem imagem: nil")
    check(!raItem(4, progress: "").hasProgress && raItem(4, progress: "3/10").hasProgress, "progresso só com texto")
    check(!raItem(5, unlocked: true, progress: "10/10").hasProgress, "desbloqueada não mostra contador")
    check(raItem(6, rarity: 0).rarityText == nil, "raridade desconhecida não aparece")
    check(raItem(6, rarity: 3.25).rarityText == "3.2% dos jogadores" || raItem(6, rarity: 3.25).rarityText == "3.3% dos jogadores", "raridade baixa com 1 casa")
    check(raItem(6, rarity: 47.6).rarityText == "48% dos jogadores", "raridade alta arredonda")
    check(raItem(6, rarity: 10).rarityText == "10% dos jogadores", "raridade 10% sem casa")
    check(raItem(7, points: 1).pointsText == "1 ponto" && raItem(7, points: 0).pointsText == "0 pontos"
          && raItem(7, points: 25).pointsText == "25 pontos", "pontos no singular/plural")

    // sections
    let entries: [(group: AchievementGroup, item: AchievementItem)] = [
        (.unlocked, raItem(10, unlocked: true, date: 100)),
        (.locked, raItem(11)),
        (.unlocked, raItem(12, unlocked: true, date: 300)),
        (.unofficial, raItem(13)),
        (.locked, raItem(14, points: 10)),
        (.unlocked, raItem(15, unlocked: true, date: 200)),
        (.unsupported, raItem(16)),
        (.unlocked, raItem(17, unlocked: true, date: 300)),
        (.unlocked, raItem(18, unlocked: true)),
    ]
    let sections = AchievementSections.build(entries)
    check(sections.map { $0.group } == [.locked, .unlocked, .unsupported, .unofficial], "seções: bloqueadas, desbloqueadas, sem suporte, não oficiais")
    check(sections[0].items.map { $0.id } == [11, 14], "bloqueadas mantêm a ordem do servidor")
    check(sections[1].items.map { $0.id } == [12, 17, 15, 10, 18], "desbloqueadas: mais recentes primeiro, empate pela ordem, sem data por último")
    check(sections[0].totalPoints == 15, "soma de pontos da seção")
    check(sections[0].title == "Para desbloquear" && sections[1].title == "Desbloqueadas", "títulos das seções")
    check(Set(sections.map { $0.id }).count == sections.count, "ids das seções são únicos")
    check(AchievementSections.build([]).isEmpty, "sem conquistas, sem seções")
    check(AchievementSections.build([(.locked, raItem(1))]).map { $0.group } == [.locked], "uma só seção")
    let reversed = AchievementSections.build(Array(entries.reversed()))
    check(reversed.map { $0.group } == sections.map { $0.group }, "a ordem das seções não depende da ordem da entrada")
    check(reversed[1].items.prefix(2).map { $0.id }.sorted() == [12, 17], "as mais recentes continuam no topo")

    // game summary
    func summary(_ total: Int, _ unlocked: Int, points: Int = 100, got: Int = 40) -> GameSummary {
        return GameSummary(gameId: 1, title: "Jogo", badgeURL: nil, total: total, unlocked: unlocked,
                           unsupported: 0, pointsTotal: points, pointsUnlocked: got)
    }
    check(summary(0, 0).fraction == 0 && !summary(0, 0).isComplete, "jogo sem conquistas: 0%, não completo")
    check(summary(0, 0).progressText == "Este jogo ainda não tem conquistas", "texto de jogo sem conquistas")
    check(abs(summary(10, 4).fraction - 0.4) < 1e-9, "fração 4/10")
    check(summary(10, 10).isComplete && summary(10, 10).fraction == 1, "completo")
    check(!summary(10, 9).isComplete, "9 de 10 não é completo")
    check(summary(10, 12).fraction == 1, "fração limitada a 1")
    check(summary(10, 4).progressText == "4 de 10 conquistas", "texto de progresso")
    check(summary(10, 4, points: 100, got: 40).pointsText == "40 de 100 pontos", "texto de pontos")
    check(summary(10, 4, points: 1, got: 0).pointsText == "0 de 1 ponto", "texto de pontos no singular")

    // pop-up queue
    func toast(_ id: Int, _ style: AchievementToast.Style = .unlocked) -> AchievementToast {
        return AchievementToast(id: id, style: style, title: "t\(id)", subtitle: "", points: 0, badgeURL: nil)
    }
    var queue = ToastQueue()
    check(queue.current == nil && queue.waiting.isEmpty, "fila começa vazia")
    check(queue.finish() == nil && queue.current == nil, "terminar com a fila vazia não faz nada")
    check(queue.push(toast(1)), "o primeiro vai direto para a tela")
    check(queue.current?.id == 1, "primeiro na tela")
    check(!queue.push(toast(2)) && !queue.push(toast(3)), "os seguintes esperam")
    check(queue.waiting.map { $0.id } == [2, 3], "ordem de espera")
    check(queue.finish()?.id == 2 && queue.current?.id == 2, "terminar mostra o próximo")
    check(queue.finish()?.id == 3, "e o seguinte")
    check(queue.finish() == nil && queue.current == nil && queue.waiting.isEmpty, "e depois nada")
    check(queue.push(toast(4)) && queue.current?.id == 4, "depois de esvaziar, volta a ir direto")
    queue.push(toast(5)); queue.push(toast(6))
    queue.clear()
    check(queue.current == nil && queue.waiting.isEmpty, "limpar esvazia tudo")

    var flood = ToastQueue()
    flood.push(toast(0))
    for i in 1...30 { flood.push(toast(i)) }
    check(flood.waiting.count == ToastQueue.maxWaiting, "fila de espera tem limite")
    check(flood.current?.id == 0, "o da tela não é descartado")
    check(flood.waiting.first?.id == 21 && flood.waiting.last?.id == 30, "descarta os mais antigos que esperam")

    var timing = ToastQueue()
    let aToast = toast(1, .unlocked), cToast = toast(2, .completed), iToast = toast(3, .info)
    check(timing.duration(of: aToast) == 5 && timing.duration(of: cToast) == 6.5 && timing.duration(of: iToast) == 3.5, "duração sem fila")
    timing.push(aToast); timing.push(cToast)
    check(timing.duration(of: aToast) == 3 && timing.duration(of: cToast) == 3 && timing.duration(of: iToast) == 3, "duração menor com fila")
    check(ToastQueue.maxWaiting >= 5, "limite de espera razoável")

    // texts
    check(RAText.points(1) == "1 ponto" && RAText.points(2) == "2 pontos" && RAText.points(0) == "0 pontos", "RAText.points")
    check(RAText.signInError(.ok, message: nil, usedPassword: true).isEmpty, "login ok: sem erro")
    check(RAText.signInError(.credentials, message: nil, usedPassword: true).contains("senha"), "senha errada")
    check(RAText.signInError(.credentials, message: nil, usedPassword: false).contains("expirou"), "token vencido")
    check(RAText.signInError(.other, message: "timeout", usedPassword: true).contains("(timeout)"), "erro de rede traz a mensagem")
    check(!RAText.signInError(.other, message: "  ", usedPassword: true).contains("("), "mensagem em branco é ignorada")
    check(!RAText.signInError(.other, message: nil, usedPassword: true).isEmpty, "erro de rede sem mensagem")
    check(RAText.signInError(.aborted, message: nil, usedPassword: true).contains("cancelado"), "login cancelado")
    check(RAText.loadError(.ok, message: nil).isEmpty, "carregar ok: sem erro")
    check(RAText.loadError(.unknownGame, message: nil).contains("não está no RetroAchievements"), "jogo desconhecido")
    check(RAText.loadError(.credentials, message: nil).contains("Ajustes"), "carregar sem sessão")
    check(RAText.loadError(.other, message: "HTTP 500").contains("(HTTP 500)"), "carregar com erro traz a mensagem")
    check(RAText.serverError(nil) == "O RetroAchievements recusou um envio.", "erro do servidor sem texto")
    check(RAText.serverError("  ") == "O RetroAchievements recusou um envio.", "erro do servidor em branco")
    check(RAText.serverError(" Token inválido\n") == "RetroAchievements: Token inválido", "erro do servidor aparado")
    // the password must never be part of any text
    check(!RAText.signInError(.credentials, message: "minhasenha", usedPassword: true).contains("minhasenha"), "mensagem do erro de credencial não é repetida")
}

print("\(checks) verificações, \(failures) falhas")
exit(failures == 0 ? 0 : 1)

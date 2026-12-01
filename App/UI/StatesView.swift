import SwiftUI
import UIKit

/// The 10 save-state slots of the current save file.
struct StatesView: View {
    @ObservedObject var session: EmulatorSession
    let closeMenu: () -> Void

    @State private var slots: [StateSlotInfo] = []
    @State private var overwriteSlot: Int?
    @State private var loadSlot: Int?
    @State private var deleteSlot: Int?

    private var linked: Bool { return session.linkMode != .none }

    var body: some View {
        List {
            if linked {
                Section {
                    Text("Os save states ficam indisponíveis enquanto há um link ativo. Desconecte o link para usá-los.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(slots) { slot in
                    row(slot)
                }
            } footer: {
                Text("Carregar um estado também restaura o save do jogo daquele momento. O save atual é copiado antes para um backup (Tela inicial > Saves).")
            }
        }
        .navigationTitle("Save states")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .confirmationDialog("Substituir o estado salvo?", isPresented: flag($overwriteSlot), titleVisibility: .visible, presenting: overwriteSlot) { slot in
            Button("Substituir o slot \(slot)", role: .destructive) {
                save(slot)
            }
            Button("Cancelar", role: .cancel) {}
        } message: { slot in
            Text("O slot \(slot) já tem um estado. Ele será substituído pelo momento atual.")
        }
        .confirmationDialog("Apagar o estado?", isPresented: flag($deleteSlot), titleVisibility: .visible, presenting: deleteSlot) { slot in
            Button("Apagar o slot \(slot)", role: .destructive) {
                session.deleteState(slot: slot)
                reload()
            }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("Carregar este estado?", isPresented: flag($loadSlot), presenting: loadSlot) { slot in
            Button("Carregar o slot \(slot)") {
                if session.loadState(slot: slot) {
                    closeMenu()
                }
                reload()
            }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("O jogo volta para aquele momento e o save do jogo também volta ao que era então. Seu save atual é copiado para um backup antes.")
        }
    }

    private func row(_ slot: StateSlotInfo) -> some View {
        HStack(spacing: 12) {
            thumbnail(slot)
            VStack(alignment: .leading, spacing: 3) {
                Text("Slot \(slot.slot)")
                    .font(.headline)
                if slot.exists, let date = slot.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Vazio")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(spacing: 6) {
                Button("Salvar") {
                    if slot.exists {
                        overwriteSlot = slot.slot
                    } else {
                        save(slot.slot)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button("Carregar") {
                    loadSlot = slot.slot
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!slot.exists)
            }
        }
        .disabled(linked)
        .swipeActions {
            if slot.exists && !linked {
                Button(role: .destructive) {
                    deleteSlot = slot.slot
                } label: {
                    Label("Apagar", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func thumbnail(_ slot: StateSlotInfo) -> some View {
        if let image = slot.thumbnail {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .aspectRatio(3.0 / 2.0, contentMode: .fit)
                .frame(width: 96)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.gray.opacity(0.25))
                .frame(width: 96, height: 64)
                .overlay(Text(slot.exists ? "" : "—").foregroundStyle(.secondary))
        }
    }

    private func save(_ slot: Int) {
        _ = session.saveState(slot: slot)
        reload()
    }

    private func reload() {
        slots = session.stateStore.allInfo()
    }

    private func flag(_ value: Binding<Int?>) -> Binding<Bool> {
        return Binding(
            get: { value.wrappedValue != nil },
            set: { newValue in
                if !newValue { value.wrappedValue = nil }
            }
        )
    }
}

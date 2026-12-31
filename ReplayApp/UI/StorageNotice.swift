import SwiftUI

/// Said while nothing can be saved, wherever the reader can do something about
/// it. Gone by itself once a save lands.
struct StorageNotice: View {
    @Environment(AppModel.self) private var model
    @State private var isTrying = false
    static let stillFull = "There still isn’t enough space."

    var body: some View {
        if model.storageIsFull {
            VStack(alignment: .leading, spacing: 4) {
                Text("Storage is almost full. Manstu can’t save its progress until you free up some space.")
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    isTrying = true
                    Task {
                        await model.checkpointNow()
                        isTrying = false
                        if model.storageIsFull { Listener.say(Self.stillFull) }
                    }
                } label: {
                    Text("Try again")
                        .wordsAsButton()
                        .font(ReplayStyle.buttonLabel)
                        .frame(minWidth: ReplayStyle.button, minHeight: ReplayStyle.button)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(ReplayStyle.ink)
                .disabled(isTrying)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

import Foundation

/// The keys of the television's remote: the ones its list gave at its attach (`TVFacts.remoteKeys`), pressed as
/// IRCC with the registration's cookie (`ScalarClient.sendKey`). A television in standby takes keys and says it
/// took them, and lights its panel for some of them and not others: of those tried on one, `VolumeUp` and `Home`
/// left it dark and `Tv` and `TvPower` lit it. The app does not light a panel the reader did not ask to have lit,
/// so a television that says it is in standby is pressed its power key alone.
extension TVDriver {
    /// The name of the power key in a television's list: the key Sony's own app presses to switch a television on,
    /// and off. The one key pressed on a television in standby.
    public nonisolated static let powerKey = "TvPower"

    /// Presses the key of the television's remote named as `key` is, by the code the television's list gave for
    /// that name. What it came to, for the screen to say.
    ///
    /// Turned away at the door with nothing sent, no line put up and the line left as it was, the result saying
    /// why: a name the list does not hold (`Pressed.notListed`); the link gone, which says that the app is not
    /// connected; a television that cannot be asked, for which the registration it wants, or that the app is not
    /// connected, is said as a protect says it (`whyCannotBeAsked`).
    ///
    /// Then the television is made sure of as before any operation (`DeviceLink.ensureUp`), which asks which
    /// television answers before anything that carries the cookie goes (`check`); a check that said no, or heard
    /// something else than the television saying which it is, has nothing sent, and the result says what it left
    /// on the line. Then the power (`ScalarClient.powerStatus`), unless the television said it was active within
    /// `powerKnownFor`, so that keys pressed in a row are not each preceded by a read: a television that says it
    /// is in standby is sent nothing, and the result says so (`Pressed.inStandby`). A key taken is no word of
    /// the power, since a television in standby takes keys too. The power key goes whatever the power, and after
    /// it, whatever it came to, the power is not known until it is read again.
    ///
    /// Silence on the read is a read's, said and given up on as the link says one; silence on the key may be a
    /// key that arrived, and is said in the sentence a delete's silence is said in (`mayHaveArrived`), and not
    /// sent again. Any other answer is said in the television's words, on the line and in the result, and one
    /// for the cookie puts down that the registration is wanted (`note`). A read or a key that went through
    /// clears the line of what went wrong.
    public func press(_ key: TVRemoteKey) async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        guard let listed = facts.remoteKeys.first(where: { $0.name == key.name }) else { return .notListed }
        guard canBeAsked(on: link) else { return .notDone(whyCannotBeAsked) }
        let owner = link.owner
        guard await link.ensureUp(evenIfRecent: link.checksAgain), mayBeSent(on: link),
              let client = link.client as? ScalarClient else {
            return .notDone(owner?.problem ?? whyNotConnected)
        }
        let isPower = listed.name == Self.powerKey
        var sending = false
        do {
            if !isPower, !isKnownActive(link) {
                let power = try await client.powerStatus()
                owner?.problem = nil
                guard power == "active" else {
                    activeAt = nil
                    return .inStandby
                }
                activeAt = (Date(), link.generation)
            }
            if isPower { activeAt = nil }
            sending = true
            try await client.sendKey(listed.code)
            owner?.problem = nil
            return .pressed
        } catch let error as any DeviceError where error.failure == .silent {
            guard sending else {
                say(error, on: link)
                return .notDone(owner?.problem ?? whyNotConnected)
            }
            _ = link.say(.silentAfterSending(sentence: Self.mayHaveArrived))
            return .notDone(Self.mayHaveArrived)
        } catch is DeviceLetGo {
            // Not sent: the client was retired, as for a delete of a reservation.
            return .notDone(Self.notConnected)
        } catch {
            say(error, on: link)
            return .notDone((error as? any DeviceError)?.explanation ?? String(describing: error))
        }
    }

    /// Whether the television in play said it was active within `powerKnownFor`.
    private func isKnownActive(_ link: DeviceLink) -> Bool {
        guard let active = activeAt, active.generation == link.generation else { return false }
        return Date().timeIntervalSince(active.at) < powerKnownFor
    }
}

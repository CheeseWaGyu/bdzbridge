import Foundation

/// The keys of the television's remote: the ones its list gave at its attach (`TVFacts.remoteKeys`), pressed as
/// IRCC with the registration's cookie (`ScalarClient.sendKey`). A television in standby takes keys and says it
/// took them, and lights its panel for some of them and not others: of those tried on one, `VolumeUp` and `Home`
/// left it dark and `Tv` and `TvPower` lit it. The app does not light a panel the reader did not ask to have lit,
/// so a television that says it is in standby is pressed its power key alone. The power is also read quietly, for
/// the remote's screen to say before anything is pressed (`power`).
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
    /// key that arrived, and is said as an instruction's silence is said (`instructionMayHaveArrived`), where to
    /// look being the television's screen and not a list, and not sent again. Any other answer is said in the
    /// television's words, on the line and in the result, and one for the cookie puts down that the registration
    /// is wanted (`note`). A read or a key that went through clears the line of what went wrong.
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
            _ = link.say(.silentAfterSending(sentence: Self.instructionMayHaveArrived))
            return .notDone(Self.instructionMayHaveArrived)
        } catch is DeviceLetGo {
            // Not sent: the client was retired, as for a delete of a reservation.
            return .notDone(Self.notConnected)
        } catch {
            say(error, on: link)
            return .notDone((error as? any DeviceError)?.explanation ?? String(describing: error))
        }
    }

    /// The television's power, read quietly, for a screen to show before anything is pressed: on where
    /// `getPowerStatus` says `active` (`ScalarClient.powerStatus`), in standby where it says anything else.
    ///
    /// Quiet, since the reader asked for nothing: no line goes up, the line of what went wrong is neither written
    /// nor cleared, and nothing is said of a failure, which leaves the link as it was, silence included. So it is
    /// no operation as `DeviceLink.run` makes one: the television is not made sure of first, which would write the
    /// line, and is asked on the client in hand. The read carries no cookie and needs no registration, so a
    /// television that wants the app registered again is read all the same; what it does need is a link that may
    /// be sent to (`DeviceLink.mayBeSent`): the client whose attach heard the television say which it is, the
    /// session connected, and no check since having heard something else in its place. Not the driver's own door
    /// for a key (`mayBeSent(on:)`), which adds the registration. Nil for anything but a clear answer: no link, a
    /// link that may not be sent to, a television known to be away, silence, a refusal, and an answer that came
    /// once the television it was asked of had been let go of.
    ///
    /// What it says is what a key pressed after it goes by: active, a key within `powerKnownFor` goes with no read
    /// of its own first; in standby, the power is not known until a key reads it.
    public func power() async -> DevicePower? {
        guard let link, let client = link.client as? ScalarClient, !link.offline, link.mayBeSent else { return nil }
        let began = link.generation
        guard let status = try? await client.powerStatus(), !status.isEmpty, !link.letGo(since: began) else {
            return nil
        }
        guard status == "active" else {
            activeAt = nil
            return .standby
        }
        activeAt = (Date(), began)
        return .on
    }

    /// Said when a key met silence: something was sent, and whether it arrived is not known, which is why it is
    /// not sent again; where to look is the television's screen, not a list, as for the recorder's instructions
    /// (`RecorderDriver.instructionMayHaveArrived`).
    public nonisolated static let instructionMayHaveArrived = "指示の途中でテレビの応答がなくなりました。"
        + "届いている場合もあるため、送り直していません。テレビの画面で確かめてください。"

    /// Whether the television in play said it was active within `powerKnownFor`.
    private func isKnownActive(_ link: DeviceLink) -> Bool {
        guard let active = activeAt, active.generation == link.generation else { return false }
        return Date().timeIntervalSince(active.at) < powerKnownFor
    }
}

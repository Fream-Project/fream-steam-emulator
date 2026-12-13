/* Fream bridge: connects the emulator to the Fream client that started the game (Fream game bridge protocol 1).
 *
 * Active only when the game's environment has FREAM_BRIDGE="<host>:<port>/<fream game id>" (the executor's execution
 * plan sets it from the placeholder {FREAM_BRIDGE}). Then the game's invite dialogs (ActivateGameOverlayInviteDialog
 * & co.) open Fream's invite window instead of the emulator's overlay, invites sent by the game are reported to
 * Fream (which delivers them as chat invites), and received invites are no longer accepted automatically: Fream asks
 * the player and sends "join" when accepted.
 *
 * The protocol knows no emulator: players are Fream's numeric user ids ({USER_NUMID}, which this emulator uses as
 * Steam ids), and how to join a session is an opaque join token that Fream only carries from the inviter's emulator
 * to the invitee's. Here the token is a JSON object {"lobby": "<steam lobby id>", "connect": "<connect string>"}.
 *
 * One JSON object per line over TCP:
 *   emulator -> Fream: hello {protocol, game, emulator, user, capabilities}, session {join_token} ("" = none),
 *                      invite_dialog {join_token}, invite_sent {to, join_token}, invite_received {from, join_token}
 *   Fream -> emulator: join {join_token, from}
 */
#ifndef __INCLUDED_FREAM_BRIDGE_H__
#define __INCLUDED_FREAM_BRIDGE_H__

#include "common_includes.h"

namespace fream_bridge {

struct Command {
    std::string type;
    std::string join_token;
    uint64 from = 0;
};

// FREAM_BRIDGE is set.
bool active();

// Starts the connection thread once (no-op when not active). `user` = own Fream numeric id (= Steam id here).
void start(uint64 user);

// Sends one event; dropped while not connected.
void send(const nlohmann::json &event);

// Next command from Fream, if any (call on the game's callback thread).
bool poll(Command &out);

// Join token of a Steam lobby and/or rich presence connect string ("" when there is neither).
std::string make_token(uint64 lobby, const std::string &connect);

// Reads a join token; false if it is none of ours.
bool parse_token(const std::string &token, uint64 &lobby, std::string &connect);

}

#endif // __INCLUDED_FREAM_BRIDGE_H__

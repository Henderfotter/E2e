//! Experimental adapter around Signal's SPQR state machine.
//!
//! NOT wired into Gost's production message path. The caller must persist
//! state atomically and derive a dedicated 32-byte authenticator key from the
//! existing Signal session secret using a domain-separated KDF. Never reuse
//! a message key or the raw session root key.

use rand::rngs::OsRng;
use spqr::{self, ChainParams, CurrentVersion, Direction, Params, SecretOutput, Version};

const AUTH_KEY_LEN: usize = 32;

/// Local endpoint role in the SPQR conversation.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Role {
    Alice,
    Bob,
}

impl From<Role> for Direction {
    fn from(role: Role) -> Self {
        match role {
            Role::Alice => Direction::A2B,
            Role::Bob => Direction::B2A,
        }
    }
}

/// Opaque state plus the SPQR control message to carry through the relay.
pub struct Outbound {
    pub state: Vec<u8>,
    pub protocol_message: Vec<u8>,
    pub message_key: Option<Vec<u8>>,
}

/// Opaque state and any new key emitted by processing a peer protocol message.
pub struct Inbound {
    pub state: Vec<u8>,
    pub output: SecretOutput,
}

/// Start SPQR for one side of an already authenticated Signal session.
///
/// auth_key must be a dedicated 32-byte key derived from the session secret
/// with a unique, documented KDF label. This function does not perform
/// authentication or establish the underlying Signal session.
pub fn initialize(auth_key: &[u8], role: Role) -> Result<Vec<u8>, String> {
    if auth_key.len() != AUTH_KEY_LEN {
        return Err(format!("SPQR auth key must be {AUTH_KEY_LEN} bytes"));
    }

    spqr::initial_state(Params {
        direction: role.into(),
        version: Version::V1,
        min_version: Version::V1,
        auth_key,
        chain_params: ChainParams::default(),
    })
    .map_err(|error| error.to_string())
}

/// Advance local sending state. Persist returned state atomically with the
/// corresponding outbound protocol message before sending it.
pub fn send(state: &[u8]) -> Result<Outbound, String> {
    let mut rng = OsRng;
    let result = spqr::send(&state.to_vec(), &mut rng).map_err(|error| error.to_string())?;
    Ok(Outbound {
        state: result.state,
        protocol_message: result.msg,
        message_key: result.key,
    })
}

/// Process a peer SPQR control message and return the new opaque state.
pub fn receive(state: &[u8], protocol_message: &[u8]) -> Result<Inbound, String> {
    let result = spqr::recv(&state.to_vec(), &protocol_message.to_vec())
        .map_err(|error| error.to_string())?;
    Ok(Inbound {
        state: result.state,
        output: result.key,
    })
}

/// Expose negotiation state for diagnostics and compatibility checks.
pub fn version(state: &[u8]) -> Result<CurrentVersion, String> {
    spqr::current_version(&state.to_vec()).map_err(|error| error.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_wrong_authenticator_key_size() {
        assert!(initialize(&[0u8; 31], Role::Alice).is_err());
    }

    #[test]
    fn initializes_both_roles_with_v1_negotiation() {
        let auth_key = [7u8; AUTH_KEY_LEN];
        let alice = initialize(&auth_key, Role::Alice).expect("Alice state");
        let bob = initialize(&auth_key, Role::Bob).expect("Bob state");

        assert!(matches!(version(&alice).expect("Alice version"), CurrentVersion::StillNegotiating { version: Version::V1, min_version: Version::V1 }));
        assert!(matches!(version(&bob).expect("Bob version"), CurrentVersion::StillNegotiating { version: Version::V1, min_version: Version::V1 }));
    }
}

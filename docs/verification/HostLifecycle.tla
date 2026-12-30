\* SPDX-License-Identifier: GPL-3.0-only
---------------- MODULE HostLifecycle ----------------
EXTENDS Naturals

VARIABLES phase, clientId, pairingAccepted, gameSession, retryable
vars == <<phase, clientId, pairingAccepted, gameSession, retryable>>

Phases == {"Idle", "Discovering", "Pairing", "Ready", "Streaming", "Stopping", "Failed"}

Init ==
    /\ phase = "Idle"
    /\ clientId = 0
    /\ pairingAccepted = FALSE
    /\ gameSession = 0
    /\ retryable = FALSE

StartDiscovery ==
    /\ phase = "Idle"
    /\ phase' = "Discovering"
    /\ clientId' = 0
    /\ pairingAccepted' = FALSE
    /\ gameSession' = 0
    /\ retryable' = FALSE

ClientDiscovered ==
    \E id \in Nat \ {0}:
        /\ phase = "Discovering"
        /\ phase' = "Pairing"
        /\ clientId' = id
        /\ pairingAccepted' = FALSE
        /\ gameSession' = 0
        /\ retryable' = FALSE

PairingAccepted ==
    /\ phase = "Pairing"
    /\ clientId > 0
    /\ phase' = phase
    /\ pairingAccepted' = TRUE
    /\ UNCHANGED <<clientId, gameSession, retryable>>

TransportReady ==
    /\ phase = "Pairing"
    /\ clientId > 0
    /\ pairingAccepted
    /\ phase' = "Ready"
    /\ UNCHANGED <<clientId, pairingAccepted, gameSession, retryable>>

GameSessionStarted ==
    \E id \in Nat \ {0}:
        /\ phase = "Ready"
        /\ clientId > 0
        /\ phase' = phase
        /\ gameSession' = id
        /\ UNCHANGED <<clientId, pairingAccepted, retryable>>

StreamStarted ==
    /\ phase = "Ready"
    /\ clientId > 0
    /\ gameSession > 0
    /\ phase' = "Streaming"
    /\ UNCHANGED <<clientId, pairingAccepted, gameSession, retryable>>

StopRequested ==
    /\ phase \in {"Ready", "Streaming"}
    /\ phase' = "Stopping"
    /\ UNCHANGED <<clientId, pairingAccepted, gameSession, retryable>>

StopCompleted ==
    /\ phase = "Stopping"
    /\ phase' = "Idle"
    /\ clientId' = 0
    /\ pairingAccepted' = FALSE
    /\ gameSession' = 0
    /\ retryable' = FALSE

ClientDisconnected ==
    /\ phase \in {"Discovering", "Pairing", "Ready", "Streaming"}
    /\ phase' = "Failed"
    /\ clientId' = 0
    /\ pairingAccepted' = FALSE
    /\ gameSession' = 0
    /\ retryable' = TRUE

OperationFailed ==
    \E canRetry \in BOOLEAN:
        /\ phase \in {"Discovering", "Pairing", "Ready", "Streaming", "Stopping"}
        /\ phase' = "Failed"
        /\ clientId' = 0
        /\ pairingAccepted' = FALSE
        /\ gameSession' = 0
        /\ retryable' = canRetry

RetryRequested ==
    /\ phase = "Failed"
    /\ retryable
    /\ phase' = "Discovering"
    /\ clientId' = 0
    /\ pairingAccepted' = FALSE
    /\ gameSession' = 0
    /\ retryable' = FALSE

Next ==
    \/ StartDiscovery
    \/ ClientDiscovered
    \/ PairingAccepted
    \/ TransportReady
    \/ GameSessionStarted
    \/ StreamStarted
    \/ StopRequested
    \/ StopCompleted
    \/ ClientDisconnected
    \/ OperationFailed
    \/ RetryRequested

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ phase \in Phases
    /\ clientId \in Nat
    /\ pairingAccepted \in BOOLEAN
    /\ gameSession \in Nat
    /\ retryable \in BOOLEAN

PairingRequiresClient == pairingAccepted => clientId > 0
ReadyRequiresClient == phase \in {"Ready", "Streaming", "Stopping"} => clientId > 0
GameRequiresClient == gameSession > 0 => clientId > 0
StreamingRequiresGame == phase = "Streaming" => gameSession > 0
RetryOnlyAfterFailure == retryable => phase = "Failed"

====

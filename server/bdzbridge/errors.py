"""The server's own refusals. They are raised under the API, which knows nothing of HTTP there, and made
answers in one place (`api/app.py`), each with its class's status."""
from __future__ import annotations


class BridgeError(Exception):
    """A refusal of the server's own, in a sentence for the client. It is raised with the sentence as its one
    argument, so str() of it is the sentence."""


class NotConfigured(BridgeError):
    """No recorder has been chosen."""


class NoAnswer(BridgeError):
    """The recorder does not answer, even after a wake."""


class NotNow(BridgeError):
    """It cannot be done as things stand."""


class NoRecorderThere(BridgeError):
    """Nothing that is a recorder answered at the address."""

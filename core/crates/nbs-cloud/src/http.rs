//! The shared HTTP client and the mapping of its failures to `CloudError`.

use std::time::Duration;

use reqwest::StatusCode;
use reqwest::blocking::Client;

use crate::CloudError;

/// A blocking client: 30 s to connect, no overall timeout because uploads are long.
pub(crate) fn client() -> Result<Client, CloudError> {
    Client::builder()
        .connect_timeout(Duration::from_secs(30))
        .timeout(None::<Duration>)
        .build()
        .map_err(|_| CloudError::Network("could not start the HTTP client".into()))
}

/// Describes a transport failure with the host at most, never the full URL.
pub(crate) fn network_error(error: &reqwest::Error) -> CloudError {
    let what = if error.is_timeout() {
        "timed out"
    } else if error.is_connect() {
        "could not connect"
    } else {
        "request failed"
    };
    match error.url().and_then(|url| url.host_str()) {
        Some(host) => CloudError::Network(format!("{what} ({host})")),
        None => CloudError::Network(what.into()),
    }
}

/// A server error that carries the status and its standard reason, never the body.
pub(crate) fn status_error(status: StatusCode) -> CloudError {
    CloudError::Server {
        status: status.as_u16(),
        message: status.canonical_reason().unwrap_or("error").to_string(),
    }
}

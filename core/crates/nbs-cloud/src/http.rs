//! The shared HTTP client and the mapping of its failures to `CloudError`.

use std::time::Duration;

use reqwest::StatusCode;
use reqwest::blocking::Client;

use crate::CloudError;

/// How long one short request (token, revoke, account) may take in total.
pub(crate) const SHORT_REQUEST_TIMEOUT: Duration = Duration::from_secs(30);

/// Sent with every request: the app's name and this crate's version, nothing about the user or
/// the machine. Some proxies in front of a server refuse a request that names no user agent.
const USER_AGENT: &str = concat!("NotBoringScreenshot/", env!("CARGO_PKG_VERSION"));

/// A blocking client: 30 s to connect, no overall timeout because uploads are long, and no
/// redirects (the API never redirects, and a 308 answer is meaningful to an upload).
/// Short requests set their own timeout. The system proxy is used unless `bypass_proxy`.
pub(crate) fn client(bypass_proxy: bool) -> Result<Client, CloudError> {
    let mut builder = Client::builder()
        .user_agent(USER_AGENT)
        .connect_timeout(Duration::from_secs(30))
        .redirect(reqwest::redirect::Policy::none())
        .timeout(None::<Duration>);
    if bypass_proxy {
        builder = builder.no_proxy();
    }
    builder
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

/// True when the URL points at this machine, which is never sent through a proxy.
pub(crate) fn is_loopback(url: &str) -> bool {
    reqwest::Url::parse(url)
        .ok()
        .and_then(|u| {
            u.host_str()
                .map(|h| matches!(h, "127.0.0.1" | "localhost" | "[::1]" | "::1"))
        })
        .unwrap_or(false)
}

use idevice::IdeviceError;
use isideload::SideloadError;
use rootcause::Report;
use serde::Serialize;

/// Why something didn't work. Swift goes by `kind` to say what to do about it.
#[derive(Debug, Serialize)]
pub struct Problem {
    pub kind: String,
    pub message: String,
    /// Apple's own number for it, if it was Apple who said no.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub code: Option<i64>,
}

impl Problem {
    pub fn new(kind: &str, message: impl Into<String>) -> Self {
        Problem { kind: kind.into(), message: message.into(), code: None }
    }

    /// For when it matters what was being done.
    pub fn during(kind: &'static str) -> impl Fn(IdeviceError) -> Problem {
        move |error| Problem::new(kind, error.to_string())
    }
}

impl From<Report> for Problem {
    fn from(report: Report) -> Self {
        for node in report.iter_reports() {
            match node.downcast_current_context::<SideloadError>() {
                Some(SideloadError::AuthWithMessage(code, message)) => return Problem { kind: "auth".into(), message: message.clone(), code: Some(*code) },
                Some(SideloadError::DeveloperError(code, message)) => return Problem { kind: "developer".into(), message: message.clone(), code: Some(*code) },
                _ => {}
            }
        }
        // Reports are trees with file names and attachments in them. The first line says what went wrong.
        let text = report.format_current_context().to_string();
        Problem::new("other", text.lines().next().unwrap_or("Unknown problem").trim())
    }
}

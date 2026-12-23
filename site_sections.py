"""Documentation groups and reading order for the site and offline handbook."""

import os

groups = {
    "Overview": {
        "start": "Introduction",
        "received": "Received feedback?",
        "security": "Security problems",
        "changelog": "Changelog",
        "roadmap": "Roadmap",
        "vision": "Design goals",
        "model": "Terms & model",
        "prior": "Prior art",
    },
    "Specification": {
        "sink": "Sink",
        "destinations": "Destinations",
        "tracker": "Tracker",
        "identity": "Identity",
        "content": "Content types",
        "annotations": "Annotations",
        "privacy": "Privacy",
    },
    "SDKs & tools": {
        "clients": "Official SDKs",
        "web": "Web SDK",
        "go": "Go SDK",
        "swift": "Swift SDK",
        "python": "Python SDK",
        "android": "Android SDK",
        "cli": "Command line",
        "receiver": "Go receiver",
        "mcp": "MCP server",
    },
    "Apps": {
        "web-app": "Web app",
        "ios": "iOS app",
        "macos": "macOS app",
        "extension": "Browser extension",
    },
    "Contributors": {
        "branding": "Brand & theme",
        "ui": "UI principles",
        "contribute-web": "Web & extension",
        "contribute-apple": "Apple apps",
        "storybook": "Storybook",
    },
}

# These pages live in spec/. The decision log is a working document, so only a preview includes it.
spec = {"sink", "tracker", "identity", "destinations"}
preview = os.getenv("UFB_PREVIEW") == "1"
if preview:
    spec.add("decisions")
    groups["Specification"]["decisions"] = "Decision log"

destinations = {"registry": "Registry", "review": "Design review"}
sections = {slug: title for pages in groups.values() for slug, title in pages.items()}
sections.update(destinations)

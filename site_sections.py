"""Documentation groups and reading order for the site and offline handbook."""

groups = {
    "Overview": {
        "start": "Introduction",
        "changelog": "Changelog",
        "roadmap": "Roadmap",
        "vision": "Design goals",
        "model": "Terms & model",
        "prior": "Prior art",
    },
    "Specification": {
        "builder": "Report builder",
        "delivery": "Delivery",
        "discovery": "Destinations",
        "bundle": "Bundle format",
        "content": "Content types",
        "profiles": "Collector profiles",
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
        "safari": "Safari extension",
    },
    "Contributors": {
        "branding": "Brand & theme",
        "ui": "UI principles",
        "contribute-web": "Web & extensions",
        "contribute-apple": "Apple apps",
        "storybook": "Storybook",
    },
}

destinations = {"registry": "Registry", "review": "Design review"}
sections = {slug: title for pages in groups.values() for slug, title in pages.items()}
sections.update(destinations)

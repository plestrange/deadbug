# Security

Dead Bug is a personal project with one user, but it runs a real API with real data behind it.

## Reporting a vulnerability

Please report it privately: on this repository's **Security** tab, choose **Report a vulnerability**. Don't put the details in a public issue. If that button isn't there, open an issue asking for a private way to get in touch, without describing the problem.

Say what the problem is, how to reproduce it, and what it could expose. I'll reply as soon as I can; there's no guaranteed response time.

## What's in scope

- The API in `api/` and the app in `app/`.
- The infrastructure in `infra/` and the workflows in `.github/`.

Third-party services (Google Cloud, Firebase, Neon) and dependencies belong with their own maintainers, unless the problem is in how this project uses them.

const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/**
 * @param {{ get(name: string): string | undefined }} env
 * @returns {{ name: "brevo", apiKey: string } | { name: "resend", apiKey: string } | null}
 */
export function configuredWorkEmailProvider(env) {
  const selected = env.get("COSIGN_EMAIL_PROVIDER")?.trim().toLowerCase();
  const brevoKey = env.get("BREVO_API_KEY")?.trim();
  const resendKey = env.get("RESEND_API_KEY")?.trim();

  if (selected === "brevo") return brevoKey ? { name: "brevo", apiKey: brevoKey } : null;
  if (selected === "resend") return resendKey ? { name: "resend", apiKey: resendKey } : null;
  if (selected) return null;
  if (brevoKey) return { name: "brevo", apiKey: brevoKey };
  if (resendKey) return { name: "resend", apiKey: resendKey };
  return null;
}

function escapeHTML(value) {
  return value.replace(/[&<>"']/g, (character) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[character] ?? character);
}

/**
 * Send the existing, one-time Brand email-verification link.
 * @param {{ email: string, token: string, siteOrigin: string, nativeCallback?: boolean, provider: "brevo" | "resend", apiKey: string, from: string, senderName: string, fetcher?: typeof fetch }} options
 */
export async function sendBrandWorkEmail(options) {
  const { email, token, siteOrigin, nativeCallback = false, provider, apiKey, from, senderName } = options;
  if (!emailPattern.test(email) || !/^[A-Za-z0-9_-]{43}$/.test(token)
      || !apiKey || !from.trim() || /[\r\n]/.test(from)
      || (provider === "brevo" && !emailPattern.test(from))
      || /[\r\n]/.test(senderName)
      || typeof nativeCallback !== "boolean") return false;

  const link = nativeCallback
    ? new URL("com.join-cosign.ios://auth/brand-work-email-verification")
    : new URL("/onboarding/brand/verify-email", siteOrigin);
  link.hash = `token=${token}`;
  const linkValue = link.toString();
  const safeLink = escapeHTML(linkValue);
  const subject = "Verify your Cosign work email";
  const text = `Confirm this email to finish setting up your Brand profile. This link expires in 30 minutes.\n\n${linkValue}\n\nIf you didn’t request this, you can ignore this email.`;
  const html = `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="color-scheme" content="light">
    <meta name="supported-color-schemes" content="light">
    <title>Confirm your Cosign work email</title>
    <style>
      @media only screen and (max-width: 600px) {
        .email-shell { padding: 24px 20px !important; }
        .email-title { font-size: 28px !important; }
      }
    </style>
  </head>
  <body style="margin:0;padding:0;background-color:#ffffff;color:#201b2b;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Arial,sans-serif;-webkit-font-smoothing:antialiased;">
    <div style="display:none;max-height:0;overflow:hidden;opacity:0;color:transparent;mso-hide:all;">Verify your Cosign email.</div>
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="width:100%;border-collapse:collapse;background:#ffffff;">
      <tr>
        <td class="email-shell" align="center" style="padding:36px 24px;">
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="width:100%;max-width:520px;border-collapse:collapse;">
            <tr>
              <td style="padding:0 0 20px;color:#201b2b;font-size:21px;font-weight:750;letter-spacing:-.7px;line-height:1;">cosign<span style="color:#7651f5;">.</span></td>
            </tr>
            <tr>
              <td style="padding:24px 0 28px;border-top:1px solid #e9e5ef;border-bottom:1px solid #e9e5ef;">
                <h1 class="email-title" style="margin:0 0 12px;color:#201b2b;font-size:28px;font-weight:700;letter-spacing:-.8px;line-height:1.2;">Verify your work email</h1>
                <p style="margin:0 0 22px;color:#5f5a68;font-size:16px;line-height:1.55;">Confirm this email to finish setting up your Brand profile.</p>
                <table role="presentation" cellspacing="0" cellpadding="0" border="0" style="border-collapse:separate;border-spacing:0;">
                  <tr>
                    <td align="center" bgcolor="#7651f5" style="border:1px solid #7651f5;border-radius:8px;background:#7651f5;">
                      <a href="${safeLink}" style="display:inline-block;padding:12px 18px;border-radius:8px;color:#ffffff;font-size:15px;font-weight:650;line-height:1.25;text-align:center;text-decoration:none;">Verify email</a>
                    </td>
                  </tr>
                </table>
                <p style="margin:18px 0 0;color:#746e7c;font-size:13px;line-height:1.55;">This link expires in 30 minutes.</p>
              </td>
            </tr>
            <tr>
              <td style="padding:18px 0 0;color:#746e7c;font-size:13px;line-height:1.55;">If you didn’t ask to verify this email, you can ignore this message.</td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
  </body>
</html>`;

  const request = provider === "brevo"
    ? {
      url: "https://api.brevo.com/v3/smtp/email",
      headers: { "api-key": apiKey, "Content-Type": "application/json" },
      body: {
        sender: { email: from, name: senderName },
        to: [{ email }],
        replyTo: { email: "support@join-cosign.com", name: "Cosign Support" },
        subject,
        textContent: text,
        htmlContent: html,
      },
    }
    : {
      url: "https://api.resend.com/emails",
      headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
      body: {
        from,
        to: [email],
        reply_to: "support@join-cosign.com",
        subject,
        text,
        html,
      },
    };

  const response = await (options.fetcher ?? fetch)(request.url, {
    method: "POST",
    headers: request.headers,
    body: JSON.stringify(request.body),
    signal: AbortSignal.timeout(10_000),
  });
  return response.ok;
}

/**
 * Send a one-time invitation to a Brand workspace. The token stays in the
 * fragment so it is never included in HTTP requests or referrer headers.
 * @param {{ email: string, token: string, workspaceID: string, siteOrigin: string, provider: "brevo" | "resend", apiKey: string, from: string, senderName: string, fetcher?: typeof fetch }} options
 */
export async function sendBrandTeamInvitationEmail(options) {
  const {
    email, token, workspaceID, siteOrigin, provider, apiKey, from, senderName,
  } = options;
  if (!emailPattern.test(email) || !/^[A-Za-z0-9_-]{43}$/.test(token)
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(workspaceID)
      || !apiKey || !from.trim() || /[\r\n]/.test(from)
      || (provider === "brevo" && !emailPattern.test(from))
      || /[\r\n]/.test(senderName)) return false;

  let link;
  try {
    link = new URL("/app/brand/team", siteOrigin);
  } catch {
    return false;
  }
  link.searchParams.set("workspace", workspaceID);
  link.hash = `token=${token}`;
  const linkValue = link.toString();
  const safeLink = escapeHTML(linkValue);
  const subject = "You’re invited to a Cosign Brand workspace";
  const text = `A Brand workspace owner invited you to join their team on Cosign. Sign in with this email address to accept. The link expires in 7 days.\n\n${linkValue}\n\nIf you did not expect this invitation, you can ignore this message.`;
  const html = `<p>A Brand workspace owner invited you to join their team on Cosign. Sign in with this email address to accept. The link expires in 7 days.</p><p><a href="${safeLink}">Open invitation</a></p><p>If you did not expect this invitation, you can ignore this message.</p>`;

  const request = provider === "brevo"
    ? {
      url: "https://api.brevo.com/v3/smtp/email",
      headers: { "api-key": apiKey, "Content-Type": "application/json" },
      body: {
        sender: { email: from, name: senderName },
        to: [{ email }],
        replyTo: { email: "support@join-cosign.com", name: "Cosign Support" },
        subject,
        textContent: text,
        htmlContent: html,
      },
    }
    : {
      url: "https://api.resend.com/emails",
      headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
      body: {
        from,
        to: [email],
        reply_to: "support@join-cosign.com",
        subject,
        text,
        html,
      },
    };

  const response = await (options.fetcher ?? fetch)(request.url, {
    method: "POST",
    headers: request.headers,
    body: JSON.stringify(request.body),
    signal: AbortSignal.timeout(10_000),
  });
  return response.ok;
}

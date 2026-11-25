export interface FcmConfig {
  projectId?: string;
  clientEmail?: string;
  privateKey?: string;
}

export interface FcmAlert {
  title: string;
  body: string;
  data: Record<string, string>;
}

// shortcut: Sends FCM HTTP v1 push when secrets are configured; otherwise logs and no-ops.
export async function sendFcmAlerts(
  tokens: string[],
  alert: FcmAlert,
  cfg: FcmConfig,
): Promise<void> {
  if (tokens.length === 0) return;
  if (!cfg.projectId || !cfg.clientEmail || !cfg.privateKey) {
    console.log(`[FCM skipped - unconfigured] ${alert.title}: ${alert.body}`);
    return;
  }

  const accessToken = await createGoogleAccessToken(cfg.clientEmail, cfg.privateKey);
  const endpoint = `https://fcm.googleapis.com/v1/projects/${cfg.projectId}/messages:send`;

  await Promise.allSettled(
    tokens.map((token) =>
      fetch(endpoint, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${accessToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          message: {
            token,
            android: {
              priority: 'HIGH',
              notification: {
                channel_id: 'server_outage_channel',
                sound: 'default',
              },
            },
            notification: {
              title: alert.title,
              body: alert.body,
            },
            data: alert.data,
          },
        }),
      }),
    ),
  );
}

async function createGoogleAccessToken(clientEmail: string, pemKey: string): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = base64UrlEncode(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = base64UrlEncode(
    JSON.stringify({
      iss: clientEmail,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    }),
  );

  const signingInput = `${header}.${claim}`;
  const keyData = pemToArrayBuffer(pemKey.replace(/\\n/g, '\n'));
  const cryptoKey = await crypto.subtle.importKey(
    'pkcs8',
    keyData,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );

  const sigBuf = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    cryptoKey,
    new TextEncoder().encode(signingInput),
  );
  const jwt = `${signingInput}.${base64UrlEncodeBytes(new Uint8Array(sigBuf))}`;

  const resp = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=${encodeURIComponent(jwt)}`,
  });
  const json = (await resp.json()) as { access_token: string };
  return json.access_token;
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const body = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, '')
    .replace(/-----END PRIVATE KEY-----/, '')
    .replace(/\s+/g, '');
  const binary = atob(body);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

function base64UrlEncode(str: string): string {
  return base64UrlEncodeBytes(new TextEncoder().encode(str));
}

function base64UrlEncodeBytes(bytes: Uint8Array): string {
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

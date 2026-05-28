import fs from 'fs';
import https from 'https';
import tls from 'tls';
import path from 'path';

let httpsServer: https.Server | null = null;
let defaultSecureContext: tls.SecureContext | null = null;
let currentCertPath: string | null = null;
let currentKeyPath: string | null = null;

export function getHttpsServer() {
  return httpsServer;
}

export function createHttpsServerIfAvailable(app: any, certPath?: string, keyPath?: string, port?: number) {
  if (!certPath || !keyPath) return null;
  const resolvedCert = path.resolve(certPath);
  const resolvedKey = path.resolve(keyPath);
  if (!fs.existsSync(resolvedCert) || !fs.existsSync(resolvedKey)) return null;
  try {
    const cert = fs.readFileSync(resolvedCert);
    const key = fs.readFileSync(resolvedKey);
    defaultSecureContext = tls.createSecureContext({ cert, key });
    const options: any = {
      SNICallback: (servername: string, cb: (err: Error | null, ctx?: tls.SecureContext) => void) => {
        try {
          cb(null, defaultSecureContext as tls.SecureContext);
        } catch (e) {
          cb(e as Error);
        }
      },
      key,
      cert,
    };
    httpsServer = https.createServer(options, app);
    currentCertPath = resolvedCert;
    currentKeyPath = resolvedKey;
    if (port) httpsServer.listen(port, '0.0.0.0', () => {
      console.log(`🚀 HTTPS server running on https://localhost:${port}`);
    });
    httpsServer.on('error', (err: any) => {
      console.error('HTTPS server error:', err);
    });
    return httpsServer;
  } catch (err) {
    console.warn('Failed to create HTTPS server:', err);
    return null;
  }
}

export function updateTlsCredentialsFromFiles(certPath: string, keyPath: string) {
  const resolvedCert = path.resolve(certPath);
  const resolvedKey = path.resolve(keyPath);
  if (!fs.existsSync(resolvedCert) || !fs.existsSync(resolvedKey)) {
    throw new Error('Cert or key file not found');
  }
  const cert = fs.readFileSync(resolvedCert);
  const key = fs.readFileSync(resolvedKey);
  return updateTlsCredentials(cert, key, resolvedCert, resolvedKey);
}

export function updateTlsCredentials(certPem: Buffer, keyPem: Buffer, certPath?: string, keyPath?: string) {
  defaultSecureContext = tls.createSecureContext({ cert: certPem, key: keyPem });
  // Try to use Node's server API if available to set default context
  try {
    if (httpsServer && typeof (httpsServer as any).setSecureContext === 'function') {
      (httpsServer as any).setSecureContext({ cert: certPem, key: keyPem });
    }
  } catch (e) {
    // ignore
  }
  if (certPath) currentCertPath = certPath;
  if (keyPath) currentKeyPath = keyPath;
  console.log('TLS credentials updated in-memory');
  return true;
}

export default {
  getHttpsServer,
  createHttpsServerIfAvailable,
  updateTlsCredentialsFromFiles,
  updateTlsCredentials,
};

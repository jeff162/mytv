import express from 'express';
import fs from 'fs';
import path from 'path';
import os from 'os';
import { execSync } from 'child_process';
import httpsManager from '../httpsManager';

const router = express.Router();

function findCARoot(): string | null {
  // Priority: explicit env var, then mkcert CAROOT, then ./certs/rootCA.pem
  if (process.env.HTTPS_CA_PATH && fs.existsSync(process.env.HTTPS_CA_PATH)) {
    return process.env.HTTPS_CA_PATH;
  }

  try {
    const mkcertPath = execSync('which mkcert', { stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
    if (mkcertPath) {
      const caroot = execSync('mkcert -CAROOT').toString().trim();
      const candidate = path.join(caroot, 'rootCA.pem');
      if (fs.existsSync(candidate)) return candidate;
    }
  } catch (e) {
    // ignore
  }

  const localCandidate = path.resolve(process.cwd(), 'certs', 'rootCA.pem');
  if (fs.existsSync(localCandidate)) return localCandidate;
  return null;
}

function makeMobileConfig(base64Pem: string, displayName = 'MyTV Local CA') {
  const uuid = () => {
    try { return (globalThis as any).crypto?.randomUUID?.() ?? '' } catch { return '' }
  };
  const id1 = uuid() || '00000000-0000-0000-0000-000000000000';
  const id2 = uuid() || '00000000-0000-0000-0000-000000000001';

  return `<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n  <key>PayloadContent</key>\n  <array>\n    <dict>\n      <key>PayloadCertificateFileName</key>\n      <string>mytv-rootCA.pem</string>\n      <key>PayloadContent</key>\n      <data>${base64Pem}</data>\n      <key>PayloadDescription</key>\n      <string>Installs the MyTV local development root CA so your device trusts the local server certificate.</string>\n      <key>PayloadDisplayName</key>\n      <string>${displayName}</string>\n      <key>PayloadIdentifier</key>\n      <string>com.mytv.ca</string>\n      <key>PayloadType</key>\n      <string>com.apple.security.root</string>\n      <key>PayloadUUID</key>\n      <string>${id1}</string>\n      <key>PayloadVersion</key>\n      <integer>1</integer>\n    </dict>\n  </array>\n  <key>PayloadDisplayName</key>\n  <string>${displayName} Root CA</string>\n  <key>PayloadIdentifier</key>\n  <string>com.mytv.ca.profile</string>\n  <key>PayloadRemovalDisallowed</key>\n  <false/>\n  <key>PayloadType</key>\n  <string>Configuration</string>\n  <key>PayloadUUID</key>\n  <string>${id2}</string>\n  <key>PayloadVersion</key>\n  <integer>1</integer>\n</dict>\n</plist>`;
}

router.get('/api/https/ca', (req, res) => {
  const fmt = String(req.query.format || 'mobileconfig');
  const caPath = findCARoot();
  if (!caPath) return res.status(404).json({ error: 'CA not found on server' });

  try {
    const pem = fs.readFileSync(caPath);
    if (fmt === 'pem') {
      res.setHeader('Content-Type', 'application/x-pem-file');
      res.setHeader('Content-Disposition', 'attachment; filename="mytv-rootCA.pem"');
      return res.send(pem);
    }

    const base64 = pem.toString('base64');
    const mobile = makeMobileConfig(base64);
    res.setHeader('Content-Type', 'application/x-apple-aspen-config');
    res.setHeader('Content-Disposition', 'attachment; filename="mytv-ca.mobileconfig"');
    return res.send(mobile);
  } catch (e: any) {
    console.error('Failed to read CA file:', e);
    return res.status(500).json({ error: 'Failed to read CA file' });
  }
});

function getLanIp(): string {
  const nets = os.networkInterfaces();
  for (const name of Object.keys(nets)) {
    const list = nets[name] as any[] | undefined;
    if (!list) continue;
    for (const net of list) {
      if (net.family === 'IPv4' && !net.internal) return net.address;
    }
  }
  return '127.0.0.1';
}

router.post('/api/https/setup', (req, res) => {
  // Only allow in local / lax-auth environments by default
  if (process.env.AUTHORIZATION_REQUIRED === 'true') {
    return res.status(403).json({ error: 'Ephemeral CA generation is disabled when authorization is required.' });
  }

  try {
    execSync('which openssl', { stdio: ['ignore', 'pipe', 'ignore'] });
  } catch (e) {
    return res.status(500).json({ error: 'openssl not available on server' });
  }

  const certDir = path.resolve(process.cwd(), 'certs');
  if (!fs.existsSync(certDir)) fs.mkdirSync(certDir, { recursive: true });

  const targetCert = path.resolve(process.env.HTTPS_CERT_PATH || path.join(certDir, 'cert.pem'));
  const targetKey = path.resolve(process.env.HTTPS_KEY_PATH || path.join(certDir, 'key.pem'));
  const targetCa = path.resolve(process.env.HTTPS_CA_PATH || path.join(certDir, 'rootCA.pem'));

  if (fs.existsSync(targetCert) && fs.existsSync(targetKey) && !req.query.force) {
    return res.status(400).json({ error: 'Server certificate already exists. Use ?force=true to overwrite.' });
  }

  const tmpBase = path.join(certDir, `tmp-${Date.now()}`);
  const caKey = `${tmpBase}-ca.key`;
  const caCrt = `${tmpBase}-ca.crt`;
  const serverCsr = `${tmpBase}-server.csr`;
  const cfgPath = `${tmpBase}-openssl.cnf`;

  const mdnsName = process.env.MDNS_NAME || 'mytv';
  const lanIp = getLanIp();

  // Build an openssl config with SANs
  const altLines: string[] = [];
  let dnsIdx = 1;
  let ipIdx = 1;
  const addDNS = (v: string) => { altLines.push(`DNS.${dnsIdx++} = ${v}`); };
  const addIP = (v: string) => { altLines.push(`IP.${ipIdx++} = ${v}`); };
  addDNS('localhost');
  addIP('127.0.0.1');
  addDNS(`${mdnsName}.local`);
  if (lanIp && lanIp !== '127.0.0.1') addIP(lanIp);

  const cfg = `[req]
distinguished_name = req_distinguished_name
req_extensions = v3_req

[req_distinguished_name]

[v3_req]
subjectAltName = @alt_names

[alt_names]
${altLines.join('\n')}
`;

  try {
    fs.writeFileSync(cfgPath, cfg);

    // Generate CA key and cert (temporary)
    execSync(`openssl genrsa -out ${caKey} 2048`);
    execSync(`openssl req -x509 -new -nodes -key ${caKey} -sha256 -days 3650 -subj "/CN=MyTV Local CA" -out ${caCrt}`);

    // Generate server key and CSR
    execSync(`openssl genrsa -out ${targetKey} 2048`);
    execSync(`openssl req -new -key ${targetKey} -subj "/CN=${mdnsName}.local" -out ${serverCsr} -config ${cfgPath}`);

    // Sign server cert with CA
    execSync(`openssl x509 -req -in ${serverCsr} -CA ${caCrt} -CAkey ${caKey} -CAcreateserial -out ${targetCert} -days 3650 -sha256 -extfile ${cfgPath} -extensions v3_req`);

    // Publish only the public CA cert
    fs.copyFileSync(caCrt, targetCa);

    // Remove temporary files
    try { fs.unlinkSync(caKey); } catch { /* ignore */ }
    try { fs.unlinkSync(caCrt); } catch { /* ignore */ }
    try { fs.unlinkSync(`${tmpBase}-ca.srl`); } catch { /* ignore */ }
    try { fs.unlinkSync(serverCsr); } catch { /* ignore */ }
    try { fs.unlinkSync(cfgPath); } catch { /* ignore */ }

    console.log(`Ephemeral CA generated; cert -> ${targetCert}, key -> ${targetKey}, ca -> ${targetCa}`);
    // Update running server TLS credentials so restart is not required
    try {
      httpsManager.updateTlsCredentialsFromFiles(targetCert, targetKey);
      return res.json({ cert: targetCert, key: targetKey, ca: targetCa, restartRequired: false });
    } catch (e: any) {
      console.warn('Failed to hot-reload TLS credentials:', e?.message || e);
      return res.json({ cert: targetCert, key: targetKey, ca: targetCa, restartRequired: true });
    }
  } catch (err: any) {
    console.error('Ephemeral CA generation failed:', err?.message || err);
    return res.status(500).json({ error: 'Certificate generation failed', detail: String(err?.message || err) });
  }
});

export default router;

const http = require("http");
const fs = require("fs");
const path = require("path");
const os = require("os");
const crypto = require("crypto");

const PORT = Number(process.env.PORT || 3000);
const HOST = "0.0.0.0";

const PUBLIC_DIR = path.join(__dirname, "public");
const DATA_DIR = path.join(__dirname, "data");
const SCANS_DIR = path.join(DATA_DIR, "scans");
const INDEX_FILE = path.join(SCANS_DIR, "index.json");

fs.mkdirSync(SCANS_DIR, { recursive: true });
if (!fs.existsSync(INDEX_FILE)) {
  fs.writeFileSync(INDEX_FILE, "[]", "utf8");
}

function readIndex() {
  try {
    return JSON.parse(fs.readFileSync(INDEX_FILE, "utf8"));
  } catch {
    return [];
  }
}

function writeIndex(list) {
  fs.writeFileSync(INDEX_FILE, JSON.stringify(list, null, 2), "utf8");
}

function sendJSON(res, status, data) {
  const body = JSON.stringify(data);
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET,POST,DELETE,OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type",
    "Content-Length": Buffer.byteLength(body),
  });
  res.end(body);
}

function readBody(req, maxBytes = 150 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on("data", (chunk) => {
      total += chunk.length;
      if (total > maxBytes) {
        reject(new Error("Arquivo excede o limite de 150MB."));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => resolve(Buffer.concat(chunks)));
    req.on("error", reject);
  });
}

function getLocalIPs() {
  const nets = os.networkInterfaces();
  const ips = [];
  for (const name of Object.keys(nets)) {
    for (const net of nets[name] || []) {
      if (net.family === "IPv4" && !net.internal) {
        ips.push({ iface: name, address: net.address });
      }
    }
  }
  return ips;
}

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".usdz": "model/vnd.usdz+zip",
  ".glb": "model/gltf-binary",
  ".svg": "image/svg+xml",
  ".png": "image/png",
};

const server = http.createServer(async (req, res) => {
  if (req.method === "OPTIONS") {
    res.writeHead(204, {
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Methods": "GET,POST,DELETE,OPTIONS",
      "Access-Control-Allow-Headers": "Content-Type",
    });
    res.end();
    return;
  }

  const parsedUrl = new URL(req.url, `http://${req.headers.host || "localhost"}`);
  const pathname = parsedUrl.pathname;

  try {
    // Health check
    if (req.method === "GET" && pathname === "/api/health") {
      return sendJSON(res, 200, {
        ok: true,
        service: "House LiDAR 3D Server",
        ips: getLocalIPs(),
        port: PORT,
        timestamp: new Date().toISOString(),
      });
    }

    // List scans
    if (req.method === "GET" && pathname === "/api/scans") {
      return sendJSON(res, 200, readIndex());
    }

    // Upload scan from iPhone app or browser
    if (req.method === "POST" && pathname === "/api/scans") {
      const raw = await readBody(req);
      const payload = JSON.parse(raw.toString("utf8"));

      const id = String(payload.id || crypto.randomUUID()).replace(/[^a-zA-Z0-9_-]/g, "");
      const name = String(payload.name || "Comodo").trim() || "Comodo";

      let blueprintObj = null;
      if (typeof payload.blueprintJson === "string") {
        blueprintObj = JSON.parse(payload.blueprintJson);
      } else if (payload.blueprint && typeof payload.blueprint === "object") {
        blueprintObj = payload.blueprint;
      }

      if (blueprintObj) {
        fs.writeFileSync(
          path.join(SCANS_DIR, `${id}.json`),
          JSON.stringify(blueprintObj, null, 2),
          "utf8"
        );
      }

      let hasUsdz = false;
      if (typeof payload.usdzBase64 === "string" && payload.usdzBase64.length > 0) {
        const usdzBuf = Buffer.from(payload.usdzBase64, "base64");
        fs.writeFileSync(path.join(SCANS_DIR, `${id}.usdz`), usdzBuf);
        hasUsdz = true;
      }

      const list = readIndex().filter((item) => item.id !== id);
      const entry = {
        id,
        name,
        createdAt: new Date().toISOString(),
        hasBlueprint: Boolean(blueprintObj),
        hasUsdz,
        wallCount: blueprintObj?.walls?.length || 0,
        objectCount: blueprintObj?.objects?.length || 0,
      };
      list.unshift(entry);
      writeIndex(list);

      console.log(`[UPLOAD] Comodo recebido: "${name}" (${entry.wallCount} paredes, ${entry.objectCount} objetos)`);
      return sendJSON(res, 201, entry);
    }

    // Get blueprint JSON or USDZ file for a scan
    const scanFileMatch = pathname.match(/^\/api\/scans\/([a-zA-Z0-9_-]+)\/(blueprint|usdz)$/);
    if (req.method === "GET" && scanFileMatch) {
      const [, id, kind] = scanFileMatch;
      const ext = kind === "blueprint" ? ".json" : ".usdz";
      const filePath = path.join(SCANS_DIR, `${id}${ext}`);
      if (!fs.existsSync(filePath)) {
        return sendJSON(res, 404, { error: "Arquivo nao encontrado." });
      }
      const stat = fs.statSync(filePath);
      res.writeHead(200, {
        "Content-Type": MIME_TYPES[ext],
        "Content-Length": stat.size,
        "Access-Control-Allow-Origin": "*",
        ...(kind === "usdz" ? { "Content-Disposition": `attachment; filename="${id}.usdz"` } : {}),
      });
      fs.createReadStream(filePath).pipe(res);
      return;
    }

    // Delete scan
    const deleteMatch = pathname.match(/^\/api\/scans\/([a-zA-Z0-9_-]+)$/);
    if (req.method === "DELETE" && deleteMatch) {
      const [, id] = deleteMatch;
      const list = readIndex().filter((item) => item.id !== id);
      writeIndex(list);
      for (const ext of [".json", ".usdz"]) {
        const p = path.join(SCANS_DIR, `${id}${ext}`);
        if (fs.existsSync(p)) fs.unlinkSync(p);
      }
      return sendJSON(res, 200, { deleted: id });
    }

    // Static files
    let filePath = path.join(PUBLIC_DIR, pathname === "/" ? "index.html" : pathname);
    filePath = path.normalize(filePath);
    if (!filePath.startsWith(PUBLIC_DIR) || !fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
      res.end("404 - Nao encontrado");
      return;
    }

    const ext = path.extname(filePath).toLowerCase();
    res.writeHead(200, { "Content-Type": MIME_TYPES[ext] || "application/octet-stream" });
    fs.createReadStream(filePath).pipe(res);
  } catch (err) {
    console.error("[ERRO]", err);
    sendJSON(res, 500, { error: err.message || "Erro interno no servidor." });
  }
});

server.listen(PORT, HOST, () => {
  console.log("==================================================");
  console.log("  House LiDAR 3D - Servidor Local Ativo!");
  console.log("==================================================");
  console.log(`  No PC:      http://localhost:${PORT}`);
  const ips = getLocalIPs();
  if (ips.length > 0) {
    console.log("  No iPhone (digite no app House LiDAR 3D):");
    for (const ip of ips) {
      console.log(`    -> http://${ip.address}:${PORT}  (${ip.iface})`);
    }
  } else {
    console.log("  Conecte o PC e o iPhone na mesma rede Wi-Fi.");
  }
  console.log("==================================================");
});

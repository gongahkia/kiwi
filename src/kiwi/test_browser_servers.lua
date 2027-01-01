-- Run by script/browser-dev-servers: Vite, webpack-dev-server and PHP's own server, as they come.
return function(t)
  local part, equal, has, write, shell, until_, ask, open, work, browser, test = t.part, t.equal, t.has, t.write, t.shell, t.until_, t.ask, t.open, t.work, t.browser, t.test
  local tools = os.getenv("KIWI_DEV_SERVERS")
  local function start(name, folder, command)
    shell(("cd '%s/%s' && { %s > '%s/%s.log' 2>&1 & echo $! > '%s/%s.pid'; }"):format(work, folder, command, work, name, work, name))
  end
  local function stop(name) shell("kill $(cat '" .. work .. "/" .. name .. ".pid')"); os.remove(work .. "/" .. name .. ".pid") end
  local function value(script) return ask(1, "run", "return " .. script).value end
  local function shows(words, seconds) until_("the page to show " .. words, function()
    local facts = browser:facts(1); if facts.problem or facts.loading then return end
    return value("(document.getElementById('h') || {}).textContent || ''") == words end, seconds or 30) end
  t.configure("browser-scripts = true"); browser.printed = function() return t.said or "" end
  local port = t.base + 20

  shell("mkdir -p '" .. work .. "/vite' '" .. work .. "/webpack/src' '" .. work .. "/php'")
  write(work .. "/vite/index.html", "<title>Vite</title><h1 id=h>loading</h1><script type=module src=/main.js></script>")
  write(work .. "/vite/main.js", "import { word } from './word.js'\nconst show = w => { document.getElementById('h').textContent = w }\nshow(word)\nif (import.meta.hot) import.meta.hot.accept('./word.js', m => show(m.word))\n")
  write(work .. "/vite/word.js", "export const word = 'one'\n")
  write(work .. "/vite/vite.config.mjs", "export default { server: { port: " .. port .. " }, define: { version: 1 } }\n")

  part("vite: opened before it is up, hot reload, and a restart inside its process", function()
    assert(browser:open_text(1, tostring(port), work)); browser:place(1, browser:window(1), 2); until_("the wait", function() return test(1, "notice"):find("Nothing answers", 1, true) end)
    start("vite", "vite", tools .. "/vite"); shows("one"); ask(1, "run", "window.kept = 1")
    write(work .. "/vite/word.js", "export const word = 'two'\n"); shows("two"); equal(value("window.kept"), 1) -- over its WebSocket, without loading again
    write(work .. "/vite/vite.config.mjs", "export default { server: { port: " .. port .. " }, define: { version: 2 } }\n") -- it restarts itself for this
    until_("vite to restart", function() return t.output("grep -c 'server restarted' '" .. work .. "/vite.log'"):match("[1-9]") end, 30)
    write(work .. "/vite/word.js", "export const word = 'three'\n"); shows("three")
  end)

  part("vite: a stop and a start, and another port", function()
    stop("vite"); t.strip(1, "server stopped"); write(work .. "/vite/word.js", "export const word = 'four'\n"); start("vite", "vite", tools .. "/vite"); shows("four")
    stop("vite"); t.strip(1, "server stopped"); t.spin(0.5)
    write(work .. "/vite/vite.config.mjs", "export default { server: { port: " .. port + 1 .. " } }\n"); start("vite", "vite", tools .. "/vite")
    until_("the other port", function() return t.answers(port + 1) or t.output("nc -z ::1 " .. port + 1 .. " && echo yes") ~= "" end, 30)
    t.said = "  Local:   http://localhost:" .. port + 1 .. "/"; t.strip(1, "localhost:" .. port + 1) -- what it printed in the terminal
    equal(browser:facts(1).url:find(":" .. port .. "/", 1, true) ~= nil, true); equal(test(1, "press Open"), "pressed"); shows("four"); stop("vite")
  end)

  write(work .. "/webpack/src/index.js", "import word from './word'\ndocument.title = 'Webpack'; document.body.innerHTML = '<h1 id=h>' + word + '</h1>'\nif (module.hot) module.hot.accept('./word', () => { document.getElementById('h').textContent = require('./word').default })\n")
  write(work .. "/webpack/src/word.js", "export default 'one'\n"); shell("mkdir -p '" .. work .. "/webpack/public'"); write(work .. "/webpack/public/index.html", "<title>-</title><script defer src=main.js></script>")
  write(work .. "/webpack/webpack.config.js", "const tls = process.env.TLS; module.exports = { mode: 'development', devServer: { static: './public', hot: true, host: 'localhost', port: +process.env.PORT, server: tls ? { type: 'https', options: { cert: tls + '/cert.pem', key: tls + '/key.pem' } } : 'http' } }\n")
  part("webpack-dev-server: hot reload, an error, and a certificate of its own", function()
    start("webpack", "webpack", "PORT=" .. port + 2 .. " " .. tools .. "/webpack serve"); assert(browser:open_text(1, tostring(port + 2), work)); shows("one", 40); ask(1, "run", "window.kept = 1")
    write(work .. "/webpack/src/word.js", "export default 'two'\n"); shows("two"); equal(value("window.kept"), 1)
    write(work .. "/webpack/src/word.js", "export default (\n"); until_("the error and its file", function() for _, entry in ipairs(ask(1, "errors").errors) do if entry.text:find("word.js", 1, true) then return true end end end, 20)
    stop("webpack"); write(work .. "/webpack/src/word.js", "export default 'safe'\n")
    start("webpack", "webpack", "TLS='" .. work .. "' PORT=" .. port + 3 .. " " .. tools .. "/webpack serve"); until_("https", function() return t.answers(port + 3) or t.output("nc -z ::1 " .. port + 3 .. " && echo yes") ~= "" end, 40)
    open(1, "https://localhost:" .. port + 3 .. "/"); has(browser:facts(1).problem, "cannot prove who it is"); has(browser:facts(1).problem, "mkcert"); stop("webpack")
  end)

  write(work .. "/php/index.php", "<?php usleep(1500000); ?><title>PHP</title><h1 id=h><?= date('Y') > 2000 ? 'php' : '' ?></h1>")
  part("php: an answer that takes its time", function()
    start("php", "php", "php -S localhost:" .. port + 4); until_("php", function() return t.answers(port + 4) or t.output("nc -z ::1 " .. port + 4 .. " && echo yes") ~= "" end)
    open(1, tostring(port + 4)); shows("php"); stop("php"); t.strip(1, "server stopped"); start("php", "php", "php -S localhost:" .. port + 4); t.spin(0.5); shows("php")
  end)

  write(work .. "/again.py", [[
import http.server, sys, time, threading
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_GET(self):
        data = ("<h1 id=h>round %d</h1>" % H.round).encode(); self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
for H.round in range(1, 4):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    while not __import__("os").path.exists(sys.argv[2] + str(H.round)): time.sleep(0.05)
    server.shutdown(); server.server_close()
]])
  part("a server that restarts inside its process, with no client of its own", function()
    start("again", ".", "python3 again.py " .. port + 5 .. " '" .. work .. "/go'"); until_("the server", function() return t.answers(port + 5) end)
    open(1, "127.0.0.1:" .. port + 5); shows("round 1"); t.spin(1); write(work .. "/go1", ""); shows("round 2", 8); t.spin(1); write(work .. "/go2", ""); shows("round 3", 8); stop("again")
  end)
end

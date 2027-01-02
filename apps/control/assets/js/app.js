// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/spacestead"
import topbar from "../vendor/topbar"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#c05621"}, shadowColor: "rgba(0, 0, 0, .3)"})

// Prompt suggestion chips seed the home prompt box (docs/design.md).
document.addEventListener("click", event => {
  const chip = event.target.closest("[data-prompt-seed]")
  if (!chip) return
  const box = document.getElementById("prompt-body")
  if (!box) return
  box.value = chip.dataset.promptSeed
  box.focus()
  box.setSelectionRange(box.value.length, box.value.length)
})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}


// Stage 4: poll builder run status; reload when it finishes.
const builderPanel = document.getElementById("builder-panel")
if (builderPanel?.dataset.builderActive === "true") {
  const url = builderPanel.dataset.builderStatusUrl
  const timer = setInterval(async () => {
    try {
      const res = await fetch(url, {headers: {accept: "application/json"}})
      const data = await res.json()
      if (!["queued", "running"].includes(data.status)) {
        clearInterval(timer)
        window.location.reload()
      }
    } catch { /* keep polling */ }
  }, 3000)
}
const chatBox = document.getElementById("builder-messages")
if (chatBox) chatBox.scrollTop = chatBox.scrollHeight

// ---- Postman-style shell interactions (docs/design.md) ----
// Sidebar collapse (persisted), tree filter, Ctrl/Cmd+K search,
// builder mode segmented control, mobile chat/preview pane toggle.
const shell = document.getElementById("bs-shell")
if (shell && localStorage.getItem("bs-sidebar") === "collapsed") {
  shell.classList.add("bs-collapsed")
}
document.getElementById("bs-collapse")?.addEventListener("click", () => {
  const collapsed = shell.classList.toggle("bs-collapsed")
  localStorage.setItem("bs-sidebar", collapsed ? "collapsed" : "open")
})

const treeFilter = document.getElementById("bs-tree-filter")
treeFilter?.addEventListener("input", () => {
  const q = treeFilter.value.trim().toLowerCase()
  document.querySelectorAll("#bs-tree .bs-tree-space").forEach(space => {
    const spaceMatch = (space.dataset.tree || "").toLowerCase().includes(q)
    let anyApp = false
    space.querySelectorAll(".bs-tree-app[data-tree]").forEach(app => {
      const match = spaceMatch || (app.dataset.tree || "").toLowerCase().includes(q)
      app.style.display = match ? "" : "none"
      if (match) anyApp = true
    })
    space.style.display = !q || spaceMatch || anyApp ? "" : "none"
    if (q && anyApp) space.open = true
  })
})

document.addEventListener("keydown", event => {
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
    const input = document.getElementById("bs-global-search")
    if (input && input.offsetParent !== null) {
      event.preventDefault()
      input.focus()
      input.select()
    }
  }
})

// Close the account menu when clicking elsewhere.
document.addEventListener("click", event => {
  document.querySelectorAll("details.bs-account[open]").forEach(menu => {
    if (!menu.contains(event.target)) menu.removeAttribute("open")
  })
})

// Builder mode: keep the segmented control in sync with the radio state.
document.querySelectorAll(".bs-mode input[type=radio]").forEach(radio => {
  radio.addEventListener("change", () => {
    document.querySelectorAll(".bs-mode").forEach(label => {
      label.classList.toggle("bs-on", label.contains(radio) && radio.checked)
    })
  })
})

// Mobile workspace: toggle between builder chat and preview panes.
const workspace = document.getElementById("bs-workspace")
document.querySelectorAll("[data-pane-btn]").forEach(btn => {
  btn.addEventListener("click", () => {
    if (!workspace) return
    workspace.dataset.pane = btn.dataset.paneBtn
    document.querySelectorAll("[data-pane-btn]").forEach(b =>
      b.classList.toggle("bs-on", b === btn))
  })
})

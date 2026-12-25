// Keep the current page in view in a sidebar taller than the window.
const sidebar = document.querySelector(".sidebar");
const page = sidebar.querySelector("[aria-current]");
const reveal = (link) => {
  const box = link.getBoundingClientRect(), frame = sidebar.getBoundingClientRect();
  if (box.top < frame.top || box.bottom > Math.min(frame.bottom, innerHeight) - 48)
    sidebar.scrollTop += box.top - frame.top - frame.height / 3;
};
if (page) reveal(page);

// Mark the section being read.
const links = new Map([...sidebar.querySelectorAll(".contents a")].map((link) =>
  [document.getElementById(decodeURIComponent(link.hash.slice(1))), link]));
let here;
function mark() {
  let next;
  for (const [heading, link] of links)
    if (heading.getBoundingClientRect().top < innerHeight / 4) next = link;
  if (scrollY > 0 && innerHeight + scrollY >= document.documentElement.scrollHeight - 2)
    next = [...links.values()].at(-1);
  if (next === here) return;
  here?.classList.remove("here");
  here = next;
  here?.classList.add("here");
  if (here) reveal(here);
}
if (links.size) {
  addEventListener("scroll", mark, { passive: true });
  mark();
}

const folded = document.querySelector(".on-page");
folded?.addEventListener("click", (event) => {
  if (event.target.closest("a")) folded.open = false;
});

if (navigator.clipboard) for (const code of document.querySelectorAll(".copy .codehilite")) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "copy-code";
  button.textContent = "Copy";
  button.setAttribute("aria-live", "polite");
  let timer;
  button.onclick = async () => {
    try {
      await navigator.clipboard.writeText(code.querySelector("pre").textContent.trimEnd());
      button.textContent = "Copied";
    } catch {
      button.textContent = "Couldn’t copy";
    }
    clearTimeout(timer);
    timer = setTimeout(() => { button.textContent = "Copy"; }, 2000);
  };
  code.append(button);
}

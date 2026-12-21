// Scroll motion for the story page: smooth scrolling, reveals, counters, word-by-word lines, the drawn timeline,
// and the pinned phone whose screen follows the feature being read. Everything is skipped under Reduce Motion,
// where the page shows its final state at once.
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import Lenis from "lenis";
import { formatNumber } from "./content";

gsap.registerPlugin(ScrollTrigger);

export function reducedMotion(): boolean {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
}

/// Starts every effect under `root` and returns a cleanup.
export function startMotion(root: HTMLElement, onFeature: (index: number) => void): () => void {
  // The pinned phone follows the reader even with Reduce Motion: it is content, not decoration.
  const featureTriggers = [...root.querySelectorAll<HTMLElement>("[data-feature]")].map((el, i) =>
    ScrollTrigger.create({ trigger: el, start: "top 55%", end: "bottom 55%", onToggle: (self) => self.isActive && onFeature(i) }),
  );
  if (reducedMotion()) return () => featureTriggers.forEach((t) => t.kill());

  const lenis = new Lenis({ duration: 1.1, smoothWheel: true });
  lenis.on("scroll", ScrollTrigger.update);
  const tick = (time: number) => lenis.raf(time * 1000);
  gsap.ticker.add(tick);
  gsap.ticker.lagSmoothing(0);

  // Anchor links scroll smoothly through Lenis.
  const onClick = (e: MouseEvent) => {
    const link = (e.target as HTMLElement).closest<HTMLAnchorElement>("a[href^='#']");
    if (!link) return;
    const target = root.querySelector(link.getAttribute("href")!);
    if (!target) return;
    e.preventDefault();
    lenis.scrollTo(target as HTMLElement, { offset: -64 });
  };
  root.addEventListener("click", onClick);

  const ctx = gsap.context(() => {
    gsap.utils.toArray<HTMLElement>("[data-reveal]").forEach((el) => {
      gsap.from(el, {
        y: 36, opacity: 0, duration: 0.9, ease: "power3.out",
        delay: Number(el.dataset.delay ?? 0),
        scrollTrigger: { trigger: el, start: "top 88%", once: true },
      });
    });

    gsap.utils.toArray<HTMLElement>("[data-stagger]").forEach((group) => {
      gsap.from(group.children, {
        y: 28, opacity: 0, duration: 0.8, ease: "power3.out", stagger: 0.12,
        scrollTrigger: { trigger: group, start: "top 85%", once: true },
      });
    });

    gsap.utils.toArray<HTMLElement>("[data-count]").forEach((el) => {
      const end = Number(el.dataset.count);
      const decimals = Number(el.dataset.decimals ?? 0);
      const state = { value: 0 };
      gsap.to(state, {
        value: end, duration: 1.6, ease: "power2.out",
        scrollTrigger: { trigger: el, start: "top 85%", once: true },
        onUpdate: () => { el.textContent = formatNumber(state.value, decimals); },
      });
    });

    // Lines that light up word by word as they cross the screen.
    gsap.utils.toArray<HTMLElement>("[data-words]").forEach((el) => {
      gsap.fromTo(el.querySelectorAll(".word"), { opacity: 0.18 }, {
        opacity: 1, stagger: 0.08, ease: "none",
        scrollTrigger: { trigger: el, start: "top 80%", end: "bottom 45%", scrub: true },
      });
    });

    // Photos drift slightly slower than the page.
    gsap.utils.toArray<HTMLElement>("[data-parallax]").forEach((el) => {
      gsap.fromTo(el, { yPercent: -6 }, {
        yPercent: 6, ease: "none",
        scrollTrigger: { trigger: el.parentElement, start: "top bottom", end: "bottom top", scrub: true },
      });
    });

    // The origin timeline draws itself.
    gsap.utils.toArray<HTMLElement>("[data-draw]").forEach((el) => {
      gsap.fromTo(el, { scaleY: 0 }, {
        scaleY: 1, ease: "none", transformOrigin: "top",
        scrollTrigger: { trigger: el.parentElement, start: "top 70%", end: "bottom 60%", scrub: true },
      });
    });

    // The hero settles as the reader leaves it.
    const hero = root.querySelector(".s-hero .hero-art");
    if (hero) gsap.to(hero, { scale: 0.92, opacity: 0.5, ease: "none", scrollTrigger: { trigger: ".s-hero", start: "top top", end: "bottom top", scrub: true } });

    // Reading progress along the top.
    gsap.to(".progress", { scaleX: 1, ease: "none", scrollTrigger: { trigger: root, start: "top top", end: "bottom bottom", scrub: true } });
  }, root);

  return () => {
    featureTriggers.forEach((t) => t.kill());
    ctx.revert();
    root.removeEventListener("click", onClick);
    gsap.ticker.remove(tick);
    lenis.destroy();
  };
}

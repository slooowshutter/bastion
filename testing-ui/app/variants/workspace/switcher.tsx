import { motion, useMotionValue, useReducedMotion } from "framer-motion";
import { Check, ChevronDown, ChevronLeft, ChevronRight, GripVertical } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { designs } from "./layouts";

const posKey = "workspace.switcherPos";
type Props = { active: number; select: (index: number) => void };

export function Switcher({ active, select }: Props) {
    const [mounted, mount] = useState(false);
    const [open, show] = useState(false);
    const [popup, place] = useState({ bottom: 52, right: 0 });
    const root = useRef<HTMLDivElement>(null);
    const trigger = useRef<HTMLButtonElement>(null);
    const down = useRef({ x: 0, y: 0 });
    const moved = useRef(false);
    const x = useMotionValue(0);
    const y = useMotionValue(0);
    const reduced = useReducedMotion();

    function constrain() {
        x.set(Math.min(10, Math.max(226 - window.innerWidth, x.get())));
        y.set(Math.min(10, Math.max(70 - window.innerHeight, y.get())));
    }

    useEffect(() => {
        mount(true);
        try {
            const saved = JSON.parse(localStorage.getItem(posKey) || "null");
            if (Number.isFinite(saved?.x) && Number.isFinite(saved?.y)) {
                x.set(saved.x);
                y.set(saved.y);
            }
        } catch (error) {
            console.warn("Could not read the picker position", error);
        }
        constrain();
        function resize() { show(false); constrain(); }
        window.addEventListener("resize", resize);
        return () => window.removeEventListener("resize", resize);
    }, [x, y]);

    useEffect(() => {
        if (!open) return;
        function outside(event: PointerEvent) {
            if (!root.current?.contains(event.target as Node)) show(false);
        }
        function escape(event: KeyboardEvent) {
            if (event.key === "Escape") { show(false); trigger.current?.focus(); }
        }
        window.addEventListener("pointerdown", outside);
        window.addEventListener("keydown", escape);
        return () => {
            window.removeEventListener("pointerdown", outside);
            window.removeEventListener("keydown", escape);
        };
    }, [open]);

    function choose(index: number) {
        select((index + designs.length) % designs.length);
        show(false);
        trigger.current?.focus({ preventScroll: true });
    }
    function toggle() {
        const rect = root.current?.getBoundingClientRect();
        if (!rect) return;
        const height = Math.min(290, window.innerHeight - 80);
        const below = rect.top < height + 16 && window.innerHeight - rect.bottom > height + 16;
        place({ right: Math.min(0, rect.right - 272), bottom: below ? -height - 8 : Math.min(52, rect.bottom - height - 8) });
        show(!open);
    }

    if (process.env.NODE_ENV !== "development" || !mounted) return null;
    return <motion.div className="ws-picker" ref={root} style={{x, y}} role="group" aria-label="Workspace design"
        drag dragMomentum={false} dragElastic={0}
        onDragStart={() => show(false)}
        onDragEnd={() => {
            constrain();
            try { localStorage.setItem(posKey, JSON.stringify({ x: x.get(), y: y.get() })); }
            catch (error) { console.warn("Could not save the picker position", error); }
        }}
        onPointerDownCapture={e => { down.current = { x: e.clientX, y: e.clientY }; moved.current = false; }}
        onPointerMoveCapture={e => {
            if (e.buttons && Math.hypot(e.clientX - down.current.x, e.clientY - down.current.y) >= 6) moved.current = true;
        }}
        onClickCapture={e => {
            if (e.detail && (moved.current || Math.hypot(e.clientX - down.current.x, e.clientY - down.current.y) >= 6)) {
                e.preventDefault();
                e.stopPropagation();
            }
        }}
        onKeyDown={e => {
            if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
                e.preventDefault();
                choose(active + (e.key === "ArrowRight" ? 1 : -1));
            }
        }}>
        <button aria-label="Previous design" onClick={() => choose(active - 1)}><ChevronLeft /></button>
        <button ref={trigger} aria-expanded={open} aria-controls={open ? "ws-choices" : undefined} onClick={toggle}>
            <GripVertical size={14} /><span>{active + 1}</span> {designs[active].name}<ChevronDown size={13} />
        </button>
        <button aria-label="Next design" onClick={() => choose(active + 1)}><ChevronRight /></button>
        {open && <motion.div id="ws-choices" style={popup} initial={reduced ? false : { opacity: 0, y: 5 }} animate={{opacity: 1, y: 0}}
           onPointerDown={e => e.stopPropagation()}>
            {designs.map((design, index) => <button key={design.id} aria-pressed={active === index} onClick={() => choose(index)}>
                <i className={design.id} /><span>{design.name}<small>{design.note}</small></span>
                {index === active && <Check size={16} />}
            </button>)}
        </motion.div>}
    </motion.div>;
}

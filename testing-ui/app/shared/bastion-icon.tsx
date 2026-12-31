import { forwardRef } from "react";
import type { LucideProps } from "lucide-react";

/** The same full-color mark as the favicon, sized like the surrounding project glyphs. */
export const BastionIcon = forwardRef<SVGSVGElement, LucideProps>(function BastionIcon({ size = 24, className, style, "aria-label": label }, ref) {
    return (
        <svg ref={ref} width={size} height={size} className={className} style={style} role={label ? "img" : undefined} aria-label={label} aria-hidden={!label}>
            <image href="/icon.svg" width="100%" height="100%" />
        </svg>
    );
});

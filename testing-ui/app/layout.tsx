import type { Metadata } from "next";
import {
    Inter,
    Geist,
    Geist_Mono,
    JetBrains_Mono,
    IBM_Plex_Mono,
    Newsreader,
    Source_Serif_4,
    Instrument_Serif,
    Fraunces,
    DM_Sans,
    Manrope,
    Plus_Jakarta_Sans,
    Bricolage_Grotesque,
    Figtree,
    Instrument_Sans,
    Nunito,
} from "next/font/google";
import "@vscode/codicons/dist/codicon.css";
import "./globals.css";

// Every typeface a design may use. The Tailwind classes are in globals.css (font-inter, font-newsreader, ...).
const f0 = Inter({ subsets: ["latin"], variable: "--nf-inter" });
const f1 = Geist({ subsets: ["latin"], variable: "--nf-geist" });
const f2 = Geist_Mono({ subsets: ["latin"], variable: "--nf-geist-mono" });
const f3 = JetBrains_Mono({ subsets: ["latin"], variable: "--nf-jetbrains" });
const f4 = IBM_Plex_Mono({ subsets: ["latin"], variable: "--nf-plex-mono", weight: ["400", "500", "600"] });
const f5 = Newsreader({ subsets: ["latin"], variable: "--nf-newsreader", style: ["normal", "italic"] });
const f6 = Source_Serif_4({ subsets: ["latin"], variable: "--nf-source-serif", style: ["normal", "italic"] });
const f7 = Instrument_Serif({ subsets: ["latin"], variable: "--nf-instrument-serif", weight: "400", style: ["normal", "italic"] });
const f8 = Fraunces({ subsets: ["latin"], variable: "--nf-fraunces", style: ["normal", "italic"] });
const f9 = DM_Sans({ subsets: ["latin"], variable: "--nf-dm-sans" });
const f10 = Manrope({ subsets: ["latin"], variable: "--nf-manrope" });
const f11 = Plus_Jakarta_Sans({ subsets: ["latin"], variable: "--nf-jakarta" });
const f12 = Bricolage_Grotesque({ subsets: ["latin"], variable: "--nf-bricolage" });
const f13 = Figtree({ subsets: ["latin"], variable: "--nf-figtree" });
const f14 = Instrument_Sans({ subsets: ["latin"], variable: "--nf-instrument-sans" });
const f15 = Nunito({ subsets: ["latin"], variable: "--nf-nunito" });

export const metadata: Metadata = { title: "Bastion, testing UI" };

export default function RootLayout({ children }: { children: React.ReactNode }) {
    return (
        <html lang="en" className={`${f0.variable} ${f1.variable} ${f2.variable} ${f3.variable} ${f4.variable} ${f5.variable} ${f6.variable} ${f7.variable} ${f8.variable} ${f9.variable} ${f10.variable} ${f11.variable} ${f12.variable} ${f13.variable} ${f14.variable} ${f15.variable}`}>
            <body>{children}</body>
        </html>
    );
}

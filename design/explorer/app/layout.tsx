import type { Metadata } from "next";
import {
    DM_Sans,
    Fira_Code,
    Geist,
    Geist_Mono,
    IBM_Plex_Mono,
    IBM_Plex_Sans,
    IBM_Plex_Sans_Condensed,
    Instrument_Serif,
    Inter,
    JetBrains_Mono,
    Manrope,
    Newsreader,
    Space_Grotesk,
    Titillium_Web,
} from "next/font/google";
import "./globals.css";

const inter = Inter({ subsets: ["latin"], variable: "--nf-inter" });
const geist = Geist({ subsets: ["latin"], variable: "--nf-geist" });
const geistMono = Geist_Mono({ subsets: ["latin"], variable: "--nf-geist-mono" });
const jetbrains = JetBrains_Mono({ subsets: ["latin"], variable: "--nf-jetbrains" });
const plexSans = IBM_Plex_Sans({ subsets: ["latin"], weight: ["400", "500", "600", "700"], variable: "--nf-plex-sans" });
const plexMono = IBM_Plex_Mono({ subsets: ["latin"], weight: ["400", "500", "600"], variable: "--nf-plex-mono" });
const plexCondensed = IBM_Plex_Sans_Condensed({ subsets: ["latin"], weight: ["400", "500", "600", "700"], variable: "--nf-plex-condensed" });
const spaceGrotesk = Space_Grotesk({ subsets: ["latin"], variable: "--nf-space-grotesk" });
const instrumentSerif = Instrument_Serif({ subsets: ["latin"], weight: "400", style: ["normal", "italic"], variable: "--nf-instrument-serif" });
const firaCode = Fira_Code({ subsets: ["latin"], variable: "--nf-fira-code" });
const manrope = Manrope({ subsets: ["latin"], variable: "--nf-manrope" });
const dmSans = DM_Sans({ subsets: ["latin"], variable: "--nf-dm-sans" });
const newsreader = Newsreader({ subsets: ["latin"], style: ["normal", "italic"], variable: "--nf-newsreader" });
const titillium = Titillium_Web({ subsets: ["latin"], weight: ["400", "600", "700", "900"], variable: "--nf-titillium" });

const fontVariables = [
    inter,
    geist,
    geistMono,
    jetbrains,
    plexSans,
    plexMono,
    plexCondensed,
    spaceGrotesk,
    instrumentSerif,
    firaCode,
    manrope,
    dmSans,
    newsreader,
    titillium,
]
    .map((font) => font.variable)
    .join(" ");

export const metadata: Metadata = {
    title: "Pitwall IDE, 20 designs",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
    return (
        <html lang="en" className={fontVariables}>
            <body>{children}</body>
        </html>
    );
}

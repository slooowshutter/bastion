import type { NextConfig } from "next";

// Watch files by polling: with several dev servers open, macOS runs out of file events and edits stop showing.
process.env.WATCHPACK_POLLING ??= "true";

const nextConfig: NextConfig = {
    devIndicators: false,
};

export default nextConfig;

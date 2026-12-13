import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

export default defineConfig({
  site: 'https://wsl-factory.com',
  integrations: [
    starlight({
      title: 'wsl-factory',
      description: 'Run OpenHands Agent Canvas on your Windows PC and reach it from any of your devices.',
      favicon: '/favicon.svg',
      social: [{ icon: 'github', label: 'GitHub', href: 'https://github.com/romangurovich/wsl-factory' }],
      editLink: { baseUrl: 'https://github.com/romangurovich/wsl-factory/edit/main/docs/' },
      customCss: [
        '@fontsource-variable/ibm-plex-sans',
        '@fontsource/ibm-plex-mono/400.css',
        '@fontsource/ibm-plex-mono/600.css',
        './src/styles/theme.css',
      ],
      components: { Hero: './src/components/Hero.astro', Footer: './src/components/Footer.astro' },
      sidebar: [
        {
          label: 'Start here',
          items: ['start/install', 'start/first-conversation'],
        },
        {
          label: 'Guides',
          items: ['guides/everyday', 'guides/sandbox-shell', 'guides/share', 'guides/upgrade', 'guides/uninstall'],
        },
        {
          label: 'Examples',
          items: ['examples/dev-servers', 'examples/frontend-and-api', 'examples/several-conversations', 'examples/unattended-install'],
        },
        {
          label: 'Reference',
          items: ['reference/commands', 'reference/configuration', 'reference/how-it-works', 'reference/security', 'reference/troubleshooting'],
        },
      ],
    }),
  ],
});

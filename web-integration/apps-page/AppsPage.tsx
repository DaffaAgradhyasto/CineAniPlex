import manifest from './cineaniplex-apps-manifest.json';

type DownloadItem = {
  label: string;
  file: string;
  url: string;
  primary: boolean;
};

type PlatformItem = {
  id: string;
  name: string;
  subtitle: string;
  downloads: DownloadItem[];
};

function PlatformIcon({ id }: { id: string }) {
  const cls = 'h-5 w-5 shrink-0 text-amber-400';
  switch (id) {
    case 'windows':
      return (
        <svg viewBox="0 0 24 24" className={cls} fill="currentColor" aria-hidden="true">
          <path d="M3 5.5 11 4.3v7.2H3zm9.5-1.4L21 3v8.5h-8.5zM3 12.9h8v7.2l-8-1.2zm9.5 0H21V21l-8.5-1.2z" />
        </svg>
      );
    case 'android':
    case 'ios':
      return (
        <svg viewBox="0 0 24 24" className="h-5 w-5 shrink-0 text-white/75" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
          <rect x="7" y="2.5" width="10" height="19" rx="2.5" />
          <path d="M10.5 5h3M11 18.5h2" />
        </svg>
      );
    case 'macos':
      return (
        <svg viewBox="0 0 24 24" className="h-5 w-5 shrink-0 text-white/75" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
          <rect x="4" y="5" width="16" height="11" rx="1.8" />
          <path d="M2 19h20" />
        </svg>
      );
    case 'linux':
      return (
        <svg viewBox="0 0 24 24" className="h-5 w-5 shrink-0 text-white/75" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
          <rect x="3" y="4" width="18" height="16" rx="2.5" />
          <path d="m7 9 3 3-3 3M12.5 15H17" />
        </svg>
      );
    default:
      return (
        <svg viewBox="0 0 24 24" className="h-5 w-5 shrink-0 text-white/75" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
          <rect x="2.5" y="4" width="19" height="13" rx="2" />
          <path d="M8 20.5h8" />
        </svg>
      );
  }
}

export default function AppsPage() {
  const platforms = manifest.platforms as PlatformItem[];

  return (
    <main className="mx-auto max-w-7xl px-4 py-12 text-white sm:px-6 lg:px-8">
      <div className="mb-10">
        <p className="mb-3 flex items-center gap-2 text-xs font-semibold uppercase tracking-[0.2em] text-amber-400">
          <span className="inline-block h-3.5 w-0.5 bg-amber-400" />
          Download
        </p>
        <h1 className="text-4xl font-bold tracking-tight sm:text-5xl">
          Free, on every screen you own.
        </h1>
        <p className="mt-3 text-base text-white/65">
          Version <strong className="text-white">{manifest.version}</strong> · Package ID{' '}
          <code className="rounded bg-white/10 px-1.5 py-0.5 text-xs text-white/90">
            com.xarion.cineaniplex
          </code>
          . Downloads served directly from{' '}
          <a
            href={`${manifest.repository}/releases`}
            target="_blank"
            rel="noopener noreferrer"
            className="text-amber-400 underline underline-offset-4 hover:text-amber-300"
          >
            GitHub Releases
          </a>
          .
        </p>
      </div>

      <section
        aria-label="CineAniPlex Downloads"
        className="grid gap-4 sm:grid-cols-2 md:grid-cols-3 xl:grid-cols-6"
      >
        {platforms.map((platform) => {
          const isWindows = platform.id === 'windows';
          return (
            <article
              key={platform.id}
              className={
                isWindows
                  ? 'relative flex flex-col rounded-2xl border border-amber-400/50 bg-[#0d1018]/90 p-5 shadow-[0_0_24px_rgba(251,191,36,0.08)] backdrop-blur-md'
                  : 'flex flex-col rounded-2xl border border-white/10 bg-[#0d1018]/80 p-5 backdrop-blur-md transition hover:border-white/25'
              }
            >
              <header className="mb-5 flex items-start gap-3">
                <PlatformIcon id={platform.id} />
                <div className="min-w-0">
                  <h2 className="text-sm font-semibold text-white">{platform.name}</h2>
                  <p className="mt-0.5 text-xs text-white/55">{platform.subtitle}</p>
                </div>
              </header>

              <div className="mt-auto flex flex-col gap-2">
                {platform.downloads.map((item) => (
                  <a
                    key={item.file + item.label}
                    href={item.url}
                    download={item.file}
                    className={
                      item.primary
                        ? 'inline-flex w-full items-center justify-center rounded-full bg-white px-3.5 py-2.5 text-xs font-semibold text-neutral-950 transition hover:bg-amber-400'
                        : 'inline-flex w-full items-center justify-center rounded-full border border-white/15 bg-white/[0.06] px-3.5 py-2.5 text-xs font-medium text-white transition hover:border-white/30 hover:bg-white/[0.12]'
                    }
                  >
                    {item.label}
                  </a>
                ))}
              </div>
            </article>
          );
        })}
      </section>

      <p className="mt-8 max-w-4xl text-xs leading-relaxed text-white/50">
        Windows may show a &ldquo;Windows protected your PC&rdquo; box the first time: choose{' '}
        <strong className="text-white/75">More info</strong>, then{' '}
        <strong className="text-white/75">Run anyway</strong>. Android asks once to allow installs
        from your browser. The iOS and Apple TV files are unsigned, for sideloading tools. LG,
        Samsung and Apple TV take their package from a computer.{' '}
        <a
          href={manifest.repository}
          target="_blank"
          rel="noopener noreferrer"
          className="text-white/80 underline underline-offset-4 hover:text-white"
        >
          Source code on GitHub
        </a>
        .
      </p>
    </main>
  );
}

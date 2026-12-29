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

export default function AppsPage() {
  const platforms = manifest.platforms as PlatformItem[];

  return (
    <main className="mx-auto max-w-6xl px-4 py-16 text-white sm:px-6 lg:px-8">
      <div className="mb-12 text-center">
        <p className="mb-3 text-xs font-semibold uppercase tracking-[0.2em] text-amber-400">
          Download
        </p>
        <h1 className="text-4xl font-bold tracking-tight sm:text-5xl">
          Free, on every screen you own.
        </h1>
        <p className="mt-4 text-base text-white/70">
          Version <strong className="text-white">{manifest.version}</strong>. Install once and
          download updates directly from{' '}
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
        className="grid gap-5 sm:grid-cols-2 lg:grid-cols-3"
      >
        {platforms.map((platform) => (
          <article
            key={platform.id}
            className="flex flex-col justify-between rounded-2xl border border-white/10 bg-white/5 p-6 backdrop-blur-md transition hover:border-amber-400/40"
          >
            <div>
              <h2 className="text-lg font-semibold text-white">{platform.name}</h2>
              <p className="mt-1 text-sm text-white/60">{platform.subtitle}</p>
            </div>

            <div className="mt-5 flex flex-wrap gap-2">
              {platform.downloads.map((item) => (
                <a
                  key={item.file + item.label}
                  href={item.url}
                  download={item.file}
                  className={
                    item.primary
                      ? 'inline-flex items-center rounded-full bg-white px-4 py-2 text-sm font-semibold text-neutral-950 transition hover:bg-amber-400'
                      : 'inline-flex items-center rounded-full border border-white/20 bg-white/5 px-4 py-2 text-sm font-medium text-white transition hover:border-white/40 hover:bg-white/10'
                  }
                >
                  {item.label}
                </a>
              ))}
            </div>
          </article>
        ))}
      </section>

      <p className="mx-auto mt-10 max-w-4xl text-center text-xs leading-relaxed text-white/55">
        Windows may show a &ldquo;Windows protected your PC&rdquo; prompt the first time: choose{' '}
        <strong>More info</strong>, then <strong>Run anyway</strong>. Android asks once to allow
        installs from your browser. iOS and Apple TV packages are unsigned for sideloading. LG and
        Samsung TV packages are installed from a computer.{' '}
        <a
          href={manifest.repository}
          target="_blank"
          rel="noopener noreferrer"
          className="text-white/80 underline underline-offset-4 hover:text-white"
        >
          View source code on GitHub
        </a>
        .
      </p>
    </main>
  );
}

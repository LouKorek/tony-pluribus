import { Suspense, useEffect, useRef, useState } from 'react'
import { NavLink, Outlet, useLocation, useNavigate } from 'react-router-dom'
import { Check, CircleHelp, LogOut, Menu, X, ChevronsUpDown } from 'lucide-react'
import { NAV, BUILD_STAGE } from '../lib/nav'
import { useAuth } from '../lib/auth'
import { ROLE_LABEL } from '../lib/supabase'
import { cx, Spinner, useLockScroll } from '../components/ui'
import { TourProvider, useTour } from '../lib/tour'
import { STAFF_TOURS, staffTourKey } from '../lib/tours'
import { supabase } from '../lib/supabase'
import { InstallButton } from '../lib/install'
import { APP_NAME, Logo } from '../lib/brand'
import { NotificationBell } from '../components/NotificationBell'
import { SYNC_EN, SyncButton } from '../components/SyncStatus'
import { clearCache } from '../lib/offline'
import { ThemeButton } from '../lib/theme'
import { useReviewCount } from '../lib/review'

export function Brand({ compact }: { compact?: boolean }) {
  return <Logo variant="wordmark" color="neon" className={compact ? 'h-[18px]' : 'h-[22px]'} />
}

/** Project and the scouting season the screens show. A custom list, readable on the dark sidebar. */
interface MyProject { id: string; name: string; slug: string; country: string | null; current: boolean }
function SeasonPicker() {
  const { project, seasons, scoutingSeason, viewSeason, setViewSeason, refresh } = useAuth()
  const nav = useNavigate()
  const [open, setOpen] = useState(false)
  const [projects, setProjects] = useState<MyProject[]>([])
  const [switching, setSwitching] = useState(false)
  useEffect(() => { supabase.rpc('my_projects').then(({ data }) => setProjects((data as MyProject[]) ?? [])) }, [project?.id])
  async function switchTo(id: string) {
    if (id === project?.id) { setOpen(false); return }
    setSwitching(true)
    const { error } = await supabase.rpc('switch_project', { p_project: id })
    if (!error) { await clearCache(); try { sessionStorage.removeItem('tonynext.viewSeason') } catch { /* storage blocked */ } await refresh(); nav('/') }
    setSwitching(false); setOpen(false)
  }
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (!open) return
    const h = (e: MouseEvent) => { if (box.current && !box.current.contains(e.target as Node)) setOpen(false) }
    const k = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false) }
    document.addEventListener('mousedown', h); document.addEventListener('keydown', k)
    return () => { document.removeEventListener('mousedown', h); document.removeEventListener('keydown', k) }
  }, [open])
  const history = viewSeason?.id !== scoutingSeason?.id
  return (
    <div ref={box} className="relative mx-3 mb-3">
      <button type="button" data-tour="project-box" onClick={() => setOpen(o => !o)} aria-haspopup="listbox" aria-expanded={open} title="Season shown on the scouting screens"
        className={cx('flex w-full items-center justify-between rounded-lg border bg-ink-2 px-3 py-2.5 text-left', history ? 'border-neon/60' : open ? 'border-white/30' : 'border-white/10 hover:border-white/25')}>
        <div className="min-w-0">
          <div className="truncate text-sm font-semibold">{project?.name ?? 'Project'}</div>
          <div className={cx('truncate text-xs', history ? 'text-neon' : 'text-white/50')}>Scouting {viewSeason?.label ?? '—'}{history ? ' · history' : ''}</div>
        </div>
        <ChevronsUpDown size={15} className="shrink-0 text-white/30" />
      </button>
      {open && (
        <div role="listbox" className="absolute left-0 right-0 top-full z-50 mt-1 overflow-hidden rounded-lg border border-white/10 bg-ink-3 py-1 shadow-2xl">
          {projects.length > 1 && (
            <div className="border-b border-white/10 pb-1">
              <div className="px-3 pb-1 pt-1.5 text-[10px] font-semibold uppercase tracking-[.16em] text-white/40">Project</div>
              {projects.map(p => (
                <button key={p.id} type="button" disabled={switching} onClick={() => switchTo(p.id)}
                  className={cx('flex w-full items-center gap-2 px-3 py-2 text-left text-sm', p.current ? 'bg-white/10 font-semibold text-white' : 'text-white/80 hover:bg-white/5 hover:text-white')}>
                  <span className="flex-1 truncate">{p.name}{p.country ? <span className="font-normal text-white/50"> · {p.country}</span> : ''}</span>
                  {p.current ? <Check size={14} className="text-neon" /> : <span className="w-3.5" />}
                </button>
              ))}
            </div>
          )}
          <div className="px-3 pb-1 pt-1.5 text-[10px] font-semibold uppercase tracking-[.16em] text-white/40">Scouting season</div>
          {[...seasons].reverse().map(s => {
            const on = s.id === viewSeason?.id
            return (
              <button key={s.id} type="button" role="option" aria-selected={on} onClick={() => { setViewSeason(s.id); setOpen(false) }}
                className={cx('flex w-full items-center gap-2 px-3 py-2 text-left text-sm', on ? 'bg-white/10 font-semibold text-white' : 'text-white/80 hover:bg-white/5 hover:text-white')}>
                <span className="flex-1">{s.label.replace('-20', '/')}</span>
                {s.is_current_scouting && <span className="rounded bg-neon px-1.5 py-0.5 text-[10px] font-bold uppercase text-ink">Current</span>}
                {on ? <Check size={14} className="text-neon" /> : <span className="w-3.5" />}
              </button>
            )
          })}
        </div>
      )}
    </div>
  )
}

function Sidebar({ onNavigate, onClose }: { onNavigate?: () => void; onClose?: () => void }) {
  const { profile, signOut, can } = useAuth()
  const review = useReviewCount()
  const role = profile?.role
  return (
    <div className="flex h-full flex-col bg-ink pt-safe text-white">
      <div className="flex items-start justify-between pb-5 pl-5 pr-3 pt-6">
        <div>
          <Brand />
          <div className="mt-1.5 font-display uppercase text-[11px] font-semibold tracking-[.22em] text-white/40">{APP_NAME}</div>
        </div>
        <div className="-mt-2 flex items-center">
          <NotificationBell placement={onClose ? 'down-end' : 'down'} />
          {onClose && <button onClick={onClose} className="flex h-10 w-10 items-center justify-center rounded-md text-white/60 hover:bg-white/10 hover:text-white" aria-label="Close menu"><X size={20} /></button>}
        </div>
      </div>

      <SeasonPicker />

      <nav data-tour="nav" className="scroll-thin flex-1 overflow-y-auto px-3 pb-4">
        {NAV.map(g => {
          const items = g.items.filter(i => (!i.roles || (role && i.roles.includes(role))) && (!i.area || can(i.area)))
          if (!items.length) return null
          return (
            <div key={g.label || 'root'} className="mt-3 first:mt-0">
              {g.label && <div className="px-2 pb-1 pt-2 font-display uppercase text-[11px] font-semibold tracking-[.16em] text-white/35">{g.label}</div>}
              {items.map(i => {
                const live = i.stage <= BUILD_STAGE
                const Icon = i.icon
                return (
                  <NavLink
                    key={i.to}
                    to={i.to}
                    end={i.to === '/' || i.to === '/scouting'}
                    onClick={onNavigate}
                    className={({ isActive }) => cx(
                      'tap-row group flex items-center gap-2.5 rounded-md px-2 py-[7px] text-[14px] transition-colors',
                      isActive ? 'bg-neon font-semibold text-ink' : live ? 'text-white/85 hover:bg-white/6 hover:text-white' : 'text-white/40 hover:bg-white/5 hover:text-white/70',
                    )}
                  >
                    {({ isActive }) => (<>
                      <Icon size={16} className={cx('shrink-0', isActive ? 'text-ink' : '')} />
                      <span className="flex-1 truncate">{i.label}</span>
                      {i.to === '/review' && review && review.open > 0 && <span className={cx('rounded-full px-1.5 text-[11px] font-bold', isActive ? 'bg-ink text-neon' : review.urgent > 0 ? 'bg-danger text-white' : 'bg-white/15 text-white')}>{review.open}</span>}
                      {!live && !isActive && <span className="rounded bg-white/8 px-1.5 py-px text-[10px] font-semibold uppercase tracking-wide text-white/40">Soon</span>}
                    </>)}
                  </NavLink>
                )
              })}
            </div>
          )
        })}
      </nav>

      <div className="border-t border-white/10 px-3 pt-3 pb-[max(.75rem,var(--safe-bottom))]">
        <div className="mb-2 empty:hidden"><SyncButton labels={SYNC_EN} placement="up" /></div>
        <InstallButton className="mb-2" />
        <div className="flex items-center gap-3 rounded-lg px-2 py-2">
          <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-royal font-display text-sm font-semibold ">
            {(() => { const w = (profile?.full_name || profile?.username || '?').trim().split(/\s+/); return w.length > 1 ? w[0][0] + w[w.length - 1][0] : w[0].slice(0, 2) })()}
          </div>
          <div className="min-w-0 flex-1">
            <div className="truncate text-sm font-semibold">{profile?.full_name || profile?.username}</div>
            <div className="truncate text-xs text-white/50">{profile ? ROLE_LABEL[profile.role] : ''}</div>
          </div>
          <div className="-mr-1 flex shrink-0 items-center">
            <ThemeButton className="!p-1.5 text-white/50" />
            <HelpButton className="!p-1.5" />
            <button onClick={signOut} className="rounded-md p-1.5 text-white/50 hover:bg-white/10 hover:text-white" title="Sign out" aria-label="Sign out"><LogOut size={16} className="mx-auto" /></button>
          </div>
        </div>
      </div>
    </div>
  )
}

function HelpButton({ className }: { className?: string }) {
  const { hasTour, start } = useTour()
  return (
    <button data-tour="help" onClick={() => start()} disabled={!hasTour}
      className={cx('rounded-md p-2 text-white/50 hover:bg-white/10 hover:text-white disabled:opacity-30', className)}
      title="Tour of this screen" aria-label="Tour of this screen"><CircleHelp size={17} /></button>
  )
}

export default function AppShell() {
  const { profile } = useAuth()
  const loc = useLocation()
  return (
    <TourProvider tours={STAFF_TOURS} screen={staffTourKey(loc.pathname)} seen={profile?.tours_seen ?? []}
      onSeen={key => { supabase.rpc('tour_seen', { p_key: key }).then(() => {}) }}>
      <Shell />
    </TourProvider>
  )
}

function Shell() {
  const [open, setOpen] = useState(false)
  const loc = useLocation()
  useLockScroll(open)
  useEffect(() => { setOpen(false) }, [loc.pathname])
  useEffect(() => {
    if (!open) return
    const k = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false) }
    window.addEventListener('keydown', k); return () => window.removeEventListener('keydown', k)
  }, [open])
  return (
    <div className="flex h-full">
      <aside className="hidden w-[248px] shrink-0 lg:block"><div className="fixed inset-y-0 w-[248px]"><Sidebar /></div></aside>

      {open && (
        <div className="fixed inset-0 z-40 lg:hidden">
          <div className="absolute inset-0 bg-ink/60" onClick={() => setOpen(false)} />
          <div className="absolute inset-y-0 left-0 w-[min(300px,86vw)] shadow-2xl" role="dialog" aria-label="Menu">
            <Sidebar onNavigate={() => setOpen(false)} onClose={() => setOpen(false)} />
          </div>
        </div>
      )}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-30 border-b border-white/10 bg-ink pt-safe text-white lg:hidden">
          <div className="px-safe"><div className="relative flex h-14 items-center justify-between px-2">
            <div className="flex min-w-0 items-center gap-1.5">
              <button onClick={() => setOpen(true)} className="flex h-10 w-10 shrink-0 items-center justify-center rounded-md hover:bg-white/10" aria-label="Open menu" aria-expanded={open}><Menu size={22} /></button>
              <Brand compact />
            </div>
            <div className="flex items-center"><SyncButton labels={SYNC_EN} /><ThemeButton className="text-white/70" /><NotificationBell className="text-white/70" placement="down-end" /><HelpButton className="text-white/70" /></div>
          </div></div>
        </header>
        <main key={loc.pathname} className="mx-auto w-full max-w-[1440px] flex-1 px-[max(1rem,var(--safe-left))] pt-5 pb-[max(2rem,var(--safe-bottom))] sm:px-8 sm:py-9">
          <Suspense fallback={<Spinner />}><Outlet /></Suspense>
        </main>
      </div>
    </div>
  )
}

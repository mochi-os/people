// Copyright © 2026 Mochisoft OÜ
// SPDX-License-Identifier: AGPL-3.0-only
// This file is part of Mochi, licensed under the GNU AGPL v3 with the
// Mochi Application Interface Exception - see license.txt and license-exception.md.
import { useEffect, useRef, useState } from 'react'
import { Trans, useLingui } from '@lingui/react/macro'
import {
  Button,
  ColourPicker,
  ResponsiveDialog,
  ResponsiveDialogContent,
  ResponsiveDialogHeader,
  ResponsiveDialogTitle,
  EntityAvatar,
  EntityBanner,
  GeneralError,
  Input,
  Label,
  Main,
  PageHeader,
  Progress,
  Skeleton,
  Switch,
  Textarea,
  Tooltip,
  TooltipTrigger,
  TooltipContent,
  UploadProgress,
  type Upload,
  getErrorMessage,
  providerName,
  shellClipboardWrite,
  shellNavigateExternal,
  toast,
  toastAction,
  useFormat,
  usePageTitle,
  useUploadProgress,
} from '@mochi/web'
import {
  Check,
  Copy,
  Eye,
  Image as ImageIcon,
  Pencil,
  Settings,
  Upload as UploadIcon,
  X,
} from 'lucide-react'
import { personAsset } from '@/api/endpoints'
import type { PersonInformation } from '@/api/types/person'
import { formatFingerprint } from '@/lib/fingerprint'
import { profileLink } from '@/lib/profile-link'
import { resizeImage, SLOT_RESIZE } from '@/lib/resize-image'
import {
  useMyIdentity,
  usePersonInformationQuery,
  useSetAccentMutation,
  useSetNameMutation,
  useSetPrivacyMutation,
  useSetProfileMutation,
  useUploadImageMutation,
} from '@/hooks/usePerson'
import { preloadProfileMarkdown } from './profile-markdown'
import { ProfileView } from './profile-view'

// Matches the server cap (_PROFILE_MAX = 100 * 1024 in people.star).
export const PROFILE_MAX = 100 * 1024

// A profile's length as the server counts it: in code points, so an emoji or
// any other character past the Basic Multilingual Plane counts once, not as
// the two UTF-16 units of `text.length`.
export function profileLength(text: string): number {
  let count = 0
  for (const _ of text) count++
  return count
}

const ACCENT_PATTERN = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i

// Sanity cap on the *source* file the user picks — well above any real photo.
// Client-side resize brings the actual upload down to a fraction of this.
const SLOT_INPUT_MAX = 50 * 1024 * 1024

export function Profile() {
  const { t } = useLingui()
  usePageTitle(t`Profile`)

  const identity = useMyIdentity()
  const { data, isLoading, error, refetch } =
    usePersonInformationQuery(identity)

  // The bio's markdown packages come alongside the profile, not after it
  useEffect(preloadProfileMarkdown, [])

  if (!identity) {
    return (
      <Main>
        <PageHeader title={t`Profile`} />
        <div className='mx-auto w-full max-w-2xl p-4'>
          <ProfileSkeleton />
        </div>
      </Main>
    )
  }

  if (error) {
    return (
      <Main>
        <PageHeader title={t`Profile`} />
        <div className='mx-auto w-full max-w-2xl p-4'>
          <GeneralError
            minimal
            mode='inline'
            error={error}
            reset={() => refetch()}
          />
        </div>
      </Main>
    )
  }

  return (
    <Main>
      <PageHeader title={t`Profile`} />
      <div className='mx-auto w-full max-w-2xl p-3 sm:p-4'>
        {isLoading || !data ? (
          <ProfileSkeleton />
        ) : (
          <ProfileEditor person={identity} info={data} />
        )}
      </div>
    </Main>
  )
}

function ProfileSkeleton() {
  return (
    <div className='bg-card border-border overflow-hidden rounded-lg border shadow-sm'>
      {/* Banner */}
      <Skeleton className='aspect-[3/1] w-full rounded-none' />
      {/* Avatar row */}
      <div className='space-y-5 px-5 pt-3 pb-5'>
        <div className='-mt-10 flex items-end gap-3'>
          <Skeleton className='ring-card size-20 shrink-0 rounded-full ring-4' />
          <Skeleton className='mb-1 h-8 w-28' />
        </div>
        {/* Bio */}
        <div className='space-y-2'>
          <Skeleton className='h-4 w-32' />
          <Skeleton className='h-28 w-full' />
          <Skeleton className='h-3 w-24' />
        </div>
        {/* Bottom row */}
        <div className='grid grid-cols-1 gap-4 sm:grid-cols-2'>
          <div className='space-y-2'>
            <Skeleton className='h-4 w-24' />
            <div className='flex gap-2'>
              <Skeleton className='size-8 shrink-0 rounded-full' />
              <Skeleton className='h-8 w-28' />
            </div>
          </div>
          <div className='space-y-2'>
            <Skeleton className='h-4 w-20' />
            <Skeleton className='h-56 w-full' />
          </div>
        </div>
      </div>
    </div>
  )
}

function ProfileEditor({
  person,
  info,
}: {
  person: string
  info: PersonInformation
}) {
  const { t } = useLingui()
  const avatarUrl = info.avatar
    ? (personAsset(info.fingerprint, 'avatar', info.avatar) ?? null)
    : null
  const bannerUrl = info.banner
    ? (personAsset(info.fingerprint, 'banner', info.banner) ?? null)
    : null
  const faviconUrl = info.favicon
    ? personAsset(info.fingerprint, 'favicon', info.favicon)
    : null
  // Only the links the profile itself shows.
  const accounts = (info.accounts ?? []).filter((account) =>
    profileLink(account.url)
  )

  const [profile, setProfile] = useState(info.profile)
  useEffect(() => setProfile(info.profile), [info.profile])

  const [accent, setAccent] = useState(info.style.accent ?? '')
  useEffect(() => setAccent(info.style.accent ?? ''), [info.style.accent])

  const [previewOpen, setPreviewOpen] = useState(false)
  const [editingName, setEditingName] = useState(false)
  const [nameDraft, setNameDraft] = useState(info.name)
  useEffect(() => setNameDraft(info.name), [info.name])

  const profileMutation = useSetProfileMutation(person)
  const accentMutation = useSetAccentMutation(person)
  const nameMutation = useSetNameMutation(person)
  const privacyMutation = useSetPrivacyMutation(person)
  const { formatNumber } = useFormat()

  const profileDirty = profile !== info.profile
  const length = profileLength(profile)
  const tooLong = length > PROFILE_MAX
  const progress = Math.min((length / PROFILE_MAX) * 100, 100)

  const accentTrimmed = accent.trim()
  const accentValid = accentTrimmed === '' || ACCENT_PATTERN.test(accentTrimmed)
  const accentDirty = accentTrimmed !== (info.style.accent ?? '')

  const nameTrimmed = nameDraft.trim()
  const nameDirty = nameTrimmed !== info.name && nameTrimmed.length > 0

  const handleSaveProfile = async () => {
    try {
      await toastAction(profileMutation.mutateAsync(profile), {
        loading: t`Saving profile...`,
        success: t`Profile saved`,
        error: (err) => getErrorMessage(err, t`Failed to save profile`),
      })
    } catch {
      // toastAction already showed error
    }
  }

  const handleSaveAccent = async () => {
    try {
      await toastAction(accentMutation.mutateAsync(accentTrimmed), {
        loading: t`Saving...`,
        success: t`Accent saved`,
        error: (err) => getErrorMessage(err, t`Failed to save accent`),
      })
    } catch {
      // toastAction already showed error
    }
  }

  const startNameEdit = () => {
    setNameDraft(info.name)
    setEditingName(true)
  }

  const cancelNameEdit = () => {
    setEditingName(false)
    setNameDraft(info.name)
  }

  const handleSaveName = async () => {
    if (!nameDirty) return
    try {
      await toastAction(nameMutation.mutateAsync(nameTrimmed), {
        loading: t`Saving...`,
        success: t`Name saved`,
        error: (err) => getErrorMessage(err, t`Failed to save name`),
      })
      setEditingName(false)
    } catch {
      // toastAction already showed error
    }
  }

  const handleTogglePrivacy = async (checked: boolean) => {
    try {
      await toastAction(
        privacyMutation.mutateAsync(checked ? 'public' : 'private'),
        {
          loading: t`Saving...`,
          success: false,
          error: (err) =>
            getErrorMessage(err, t`Failed to save privacy setting`),
        }
      )
    } catch {
      // toastAction already showed error
    }
  }

  return (
    <div className='bg-card border-border overflow-hidden rounded-lg border shadow-sm'>
      {/* ── Banner ─────────────────────────────────────────── */}
      <div className='bg-muted relative overflow-hidden'>
        {bannerUrl ? (
          <EntityBanner src={bannerUrl} aspectRatio='3 / 1' />
        ) : (
          <div className='text-muted-foreground flex aspect-[5/2] min-h-[100px] flex-col items-center justify-center gap-2 sm:aspect-[3/1]'>
            <ImageIcon className='size-8 opacity-30' />
            <span className='text-xs opacity-50'>
              <Trans>No banner set</Trans>
            </span>
          </div>
        )}
        <div className='absolute top-3 right-3'>
          <SlotUploader person={person} slot='banner'>
            {(open, pending, progress) => (
              <>
                <Button
                  variant='outline'
                  size='sm'
                  onClick={open}
                  loading={pending}
                  icon={<UploadIcon className='size-3.5' />}
                  className='shadow-md'
                >
                  <Trans>Change banner</Trans>
                </Button>
                <UploadProgress
                  progress={progress}
                  className='bg-card mt-2 rounded-md px-2 py-1.5 shadow-md'
                />
              </>
            )}
          </SlotUploader>
        </div>
      </div>

      {/* ── Identity ───────────────────────────────────────── */}
      <div className='px-5 pb-1'>
        <div className='flex items-start justify-between gap-3'>
          <div
            className='relative -mt-10 shrink-0'
            style={{ width: 80, height: 80 }}
          >
            <div className='ring-card size-full overflow-hidden rounded-full ring-4'>
              <EntityAvatar
                src={avatarUrl}
                name={info.name}
                size='2xl'
                accent={
                  accentValid && accentTrimmed ? accentTrimmed : undefined
                }
              />
            </div>
            <SlotUploader person={person} slot='avatar'>
              {(open, pending) => (
                <Tooltip>
                  <TooltipTrigger asChild>
                    <button
                      type='button'
                      onClick={open}
                      disabled={pending}
                      aria-label={t`Upload avatar`}
                      className='border-border bg-muted text-muted-foreground hover:bg-hover hover:text-foreground focus-visible:ring-ring absolute right-0 bottom-0 flex size-6 items-center justify-center rounded-full border shadow-sm transition-colors focus-visible:ring-2 focus-visible:outline-none disabled:opacity-50'
                    >
                      <UploadIcon className='size-3' />
                    </button>
                  </TooltipTrigger>
                  <TooltipContent>{t`Upload avatar`}</TooltipContent>
                </Tooltip>
              )}
            </SlotUploader>
          </div>
          <Button
            variant='outline'
            className='mt-4 shrink-0'
            onClick={() => setPreviewOpen(true)}
          >
            <Eye className='size-3.5' />
            <Trans>Preview</Trans>
          </Button>
        </div>
        <div className='mt-2'>
          {editingName ? (
            <div className='flex items-center gap-2'>
              <Input
                value={nameDraft}
                autoFocus
                onChange={(e) => setNameDraft(e.target.value)}
                onKeyDown={(e) => {
                  if (
                    e.key === 'Enter' &&
                    nameDirty &&
                    !nameMutation.isPending
                  ) {
                    e.preventDefault()
                    handleSaveName()
                  } else if (e.key === 'Escape') {
                    cancelNameEdit()
                  }
                }}
                onBlur={() => {
                  if (!nameDirty) cancelNameEdit()
                }}
                className='h-10 max-w-xs text-xl font-semibold'
              />
              <Tooltip>
                <TooltipTrigger asChild>
                  <Button
                    variant='ghost'
                    size='sm'
                    className='size-9 shrink-0 p-0'
                    onClick={handleSaveName}
                    loading={nameMutation.isPending}
                    icon={<Check className='size-4' />}
                    disabled={!nameDirty}
                    aria-label={t({ message: 'Save name', context: 'person' })}
                  ></Button>
                </TooltipTrigger>
                <TooltipContent>
                  {t({ message: 'Save name', context: 'person' })}
                </TooltipContent>
              </Tooltip>
              <Tooltip>
                <TooltipTrigger asChild>
                  <Button
                    variant='ghost'
                    size='sm'
                    className='size-9 shrink-0 p-0'
                    onClick={cancelNameEdit}
                    aria-label={t`Cancel`}
                  >
                    <X className='size-4' />
                  </Button>
                </TooltipTrigger>
                <TooltipContent>{t`Cancel`}</TooltipContent>
              </Tooltip>
            </div>
          ) : (
            <div className='flex items-center gap-1'>
              <h1 className='min-w-0 truncate text-2xl font-bold'>
                {info.name}
              </h1>
              <Tooltip>
                <TooltipTrigger asChild>
                  <Button
                    variant='ghost'
                    size='sm'
                    className='size-7 shrink-0 p-0'
                    onClick={startNameEdit}
                    aria-label={t({ message: 'Edit name', context: 'person' })}
                  >
                    <Pencil className='size-3.5' />
                  </Button>
                </TooltipTrigger>
                <TooltipContent>
                  {t({ message: 'Edit name', context: 'person' })}
                </TooltipContent>
              </Tooltip>
            </div>
          )}
          <FingerprintRow fingerprint={info.fingerprint} />
        </div>
      </div>

      {/* ── Main content ─────────────────────────────────────── */}
      <div className='space-y-6 p-5'>
        {/* ── Bio ───────────────────────────────────────────── */}
        <div className='space-y-2'>
          <Label htmlFor='profile-markdown'>
            <Trans>Profile</Trans>
          </Label>
          <Textarea
            id='profile-markdown'
            rows={5}
            value={profile}
            onChange={(e) => setProfile(e.target.value)}
            className={
              tooLong
                ? 'border-destructive focus-visible:ring-destructive/30'
                : ''
            }
          />
          <div className='flex items-center gap-2'>
            <Progress
              aria-label={t`Profile`}
              className='h-1 flex-1'
              indicatorClassName={`duration-200 ${
                tooLong ? 'bg-destructive' : progress > 80 ? 'bg-warning' : ''
              }`}
              value={progress}
            />
            <p
              className={`shrink-0 text-xs tabular-nums ${
                tooLong ? 'text-destructive' : 'text-muted-foreground'
              }`}
            >
              {formatNumber(length, 0)} / {formatNumber(PROFILE_MAX, 0)}
            </p>
            <Button
              size='sm'
              className='ms-2'
              loading={profileMutation.isPending}
              icon={<Check className='size-3.5' />}
              disabled={!profileDirty || tooLong}
              onClick={handleSaveProfile}
            >
              <Trans>Save</Trans>
            </Button>
          </div>
        </div>

        {/* ── Networks ──────────────────────────────────────── */}
        {/* The accounts elsewhere the profile shows, as it links them. Which
            are shown is chosen in Settings › Networks, where the button goes. */}
        {accounts.length > 0 && (
          <div className='border-border/60 space-y-3 border-t pt-5'>
            <div className='flex items-center justify-between gap-2'>
              <p className='text-sm font-medium'>
                <Trans>Networks</Trans>
              </p>
              <Button
                variant='outline'
                size='sm'
                icon={<Settings className='size-3.5' />}
                onClick={() => shellNavigateExternal('/settings/user/networks')}
              >
                <Trans>Settings</Trans>
              </Button>
            </div>
            <ul className='space-y-1 text-sm'>
              {accounts.map((account) => (
                <li key={account.url}>
                  <a
                    href={account.url}
                    target='_blank'
                    rel='noopener noreferrer'
                    className='text-primary hover:underline'
                  >
                    {providerName(account.type)} · {account.identifier}
                  </a>
                </li>
              ))}
            </ul>
          </div>
        )}

        {/* ── Appearance ────────────────────────────────────── */}
        <div className='border-border/60 space-y-3 border-t pt-5'>
          <p className='text-sm font-medium'>
            <Trans>Appearance</Trans>
          </p>
          <div className='grid grid-cols-1 gap-5 sm:grid-cols-3'>
            {/* Accent colour */}
            <div className='space-y-2 sm:col-span-2'>
              <Label>
                <Trans>Accent colour</Trans>
              </Label>
              <ColourPicker
                collapsible
                value={accentValid ? accentTrimmed : ''}
                onChange={setAccent}
                onClear={() => setAccent('')}
                actions={
                  <Button
                    size='sm'
                    loading={accentMutation.isPending}
                    icon={<Check className='size-3.5' />}
                    disabled={!accentDirty || !accentValid}
                    onClick={handleSaveAccent}
                  >
                    <Trans>Save</Trans>
                  </Button>
                }
              />
            </div>

            {/* Favicon */}
            <div className='space-y-2'>
              <Label>
                <Trans>Browser icon</Trans>
              </Label>
              <div className='flex items-center gap-3'>
                <div className='border-border bg-muted flex size-10 shrink-0 items-center justify-center overflow-hidden rounded-md border'>
                  {faviconUrl ? (
                    <img
                      src={faviconUrl}
                      alt={t`Favicon`}
                      className='size-full object-contain'
                    />
                  ) : (
                    <span className='text-muted-foreground text-sm font-medium'>
                      {info.name?.[0]?.toUpperCase() ?? '?'}
                    </span>
                  )}
                </div>
                <SlotUploader person={person} slot='favicon'>
                  {(open, pending, progress) => (
                    <>
                      <Button
                        variant='outline'
                        size='sm'
                        onClick={open}
                        loading={pending}
                        icon={<UploadIcon className='size-3.5' />}
                      >
                        <Trans>Upload</Trans>
                      </Button>
                      <UploadProgress progress={progress} className='flex-1' />
                    </>
                  )}
                </SlotUploader>
              </div>
            </div>
          </div>
        </div>

        {/* ── Privacy ───────────────────────────────────────── */}
        <div className='border-border/60 space-y-3 border-t pt-5'>
          <p className='text-sm font-medium'>
            <Trans>Privacy</Trans>
          </p>
          <div className='border-border/60 flex items-center justify-between gap-4 rounded-lg border p-3'>
            <div className='min-w-0 space-y-0.5'>
              <Label htmlFor='privacy-public' className='text-sm font-medium'>
                <Trans>Directory listing</Trans>
              </Label>
            </div>
            <Switch
              id='privacy-public'
              checked={info.privacy === 'public'}
              onCheckedChange={handleTogglePrivacy}
              loading={privacyMutation.isPending}
            />
          </div>
        </div>
      </div>

      <ResponsiveDialog open={previewOpen} onOpenChange={setPreviewOpen}>
        <ResponsiveDialogContent className='sm:max-h-[90vh] sm:max-w-3xl sm:overflow-y-auto'>
          <ResponsiveDialogHeader>
            <ResponsiveDialogTitle>
              <Trans>Profile preview</Trans>
            </ResponsiveDialogTitle>
          </ResponsiveDialogHeader>
          <ProfileView
            name={info.name}
            profile={profile}
            accent={
              accentValid && accentTrimmed !== '' ? accentTrimmed : undefined
            }
            avatarUrl={avatarUrl}
            bannerUrl={bannerUrl}
            accounts={info.accounts}
            history={info.history}
          />
        </ResponsiveDialogContent>
      </ResponsiveDialog>
    </div>
  )
}

function FingerprintRow({ fingerprint }: { fingerprint: string }) {
  const { t } = useLingui()
  const [copied, setCopied] = useState(false)
  const formatted = formatFingerprint(fingerprint)

  if (!fingerprint) return null

  const handleCopy = async () => {
    const ok = await shellClipboardWrite(formatted)
    if (ok) {
      setCopied(true)
      setTimeout(() => setCopied(false), 1500)
    } else {
      toast.error(t`Failed to copy`)
    }
  }

  return (
    <button
      type='button'
      onClick={handleCopy}
      title={t`Copy your ID`}
      className='group text-muted-foreground hover:text-foreground focus-visible:ring-ring -ms-1 inline-flex items-center gap-1.5 rounded px-1 py-0.5 transition-colors focus-visible:ring-2 focus-visible:outline-none'
    >
      <span className='font-mono text-xs'>{formatted}</span>
      {copied ? (
        <Check className='text-primary size-3' />
      ) : (
        <Copy className='size-3 opacity-0 transition-opacity group-hover:opacity-100' />
      )}
    </button>
  )
}

function SlotUploader({
  person,
  slot,
  children,
}: {
  person: string
  slot: 'avatar' | 'banner' | 'favicon'
  children: (
    open: () => void,
    pending: boolean,
    progress: Upload | null
  ) => React.ReactNode
}) {
  const { t } = useLingui()
  const inputRef = useRef<HTMLInputElement>(null)
  const mutation = useUploadImageMutation(person, slot)
  const { progress, upload } = useUploadProgress()
  const [resizing, setResizing] = useState(false)

  const handleChange = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0]
    if (inputRef.current) inputRef.current.value = ''
    if (!file) return
    if (file.size > SLOT_INPUT_MAX) {
      toast.error(t`File too large`)
      return
    }
    setResizing(true)
    let resized: File
    try {
      const opts = SLOT_RESIZE[slot]
      const blob = await resizeImage(file, opts)
      const ext =
        opts.mime === 'image/png'
          ? 'png'
          : opts.mime === 'image/webp'
            ? 'webp'
            : 'jpg'
      resized = new File([blob], `${slot}.${ext}`, { type: blob.type })
    } catch (err) {
      setResizing(false)
      toast.error(getErrorMessage(err, t`Failed to load image`))
      return
    }
    setResizing(false)
    try {
      await toastAction(
        upload((onProgress) =>
          mutation.mutateAsync({ file: resized, onProgress })
        ),
        {
          loading: t`Uploading...`,
          success: t`Updated`,
          error: (err) => getErrorMessage(err, t`Upload failed`),
        }
      )
    } catch {
      // toastAction already showed error
    }
  }

  return (
    <>
      <input
        ref={inputRef}
        type='file'
        accept='image/*'
        className='hidden'
        onChange={handleChange}
      />
      {children(
        () => inputRef.current?.click(),
        resizing || mutation.isPending,
        progress
      )}
    </>
  )
}

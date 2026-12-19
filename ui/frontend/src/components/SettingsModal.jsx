import { useEffect, useState } from 'react'
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

function SettingsModal({ isOpen, onClose }) {
  const [settings, setSettings] = useState(null)
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (!isOpen) return

    fetch(`${BACKEND_ORIGIN}/api/v1/settings`)
      .then(r => r.json())
      .then(data => setSettings(data))
      .catch(console.error)
  }, [isOpen])

  const saveSettings = async () => {
    setSaving(true)

    await fetch(
      `${BACKEND_ORIGIN}/api/v1/settings`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json'
        },
        body: JSON.stringify(settings, null, 2)
      }
    )

    setSaving(false)
    onClose()
  }

  if (!isOpen) return null
  if (!settings) return null

  return (
    <div className="modal-overlay">
      <div className="modal-window">

        <div className="modal-header">
          <h2>Platform Configuration</h2>
        </div>

        <h3>Cloud Providers</h3>

        <label>
          AWS Region
          <input
            value={settings.cloud.aws.region}
            onChange={(e) =>
              setSettings({
                ...settings,
                cloud: {
                  ...settings.cloud,
                  aws: {
                    ...settings.cloud.aws,
                    region: e.target.value
                  }
                }
              })
            }
          />
        </label>

        <h3>New Relic</h3>

        <label>
          License Key
          <input
            type="password"
            value={settings.observability.newrelic.license_key}
            onChange={(e) =>
              setSettings({
                ...settings,
                observability: {
                  ...settings.observability,
                  newrelic: {
                    ...settings.observability.newrelic,
                    license_key: e.target.value
                  }
                }
              })
            }
          />
        </label>

        <h3>PMM</h3>

        <label>
          PMM URL
          <input
            value={settings.observability.pmm.url}
            onChange={(e) =>
              setSettings({
                ...settings,
                observability: {
                  ...settings.observability,
                  pmm: {
                    ...settings.observability.pmm,
                    url: e.target.value
                  }
                }
              })
            }
          />
        </label>

        <label>
          Username
          <input
            value={settings.observability.pmm.username}
            onChange={(e) =>
              setSettings({
                ...settings,
                observability: {
                  ...settings.observability,
                  pmm: {
                    ...settings.observability.pmm,
                    username: e.target.value
                  }
                }
              })
            }
          />
        </label>

        <label>
          Password
          <input
            type="password"
            value={settings.observability.pmm.password}
            onChange={(e) =>
              setSettings({
                ...settings,
                observability: {
                  ...settings.observability,
                  pmm: {
                    ...settings.observability.pmm,
                    password: e.target.value
                  }
                }
              })
            }
          />
        </label>

        <br />

        <button onClick={saveSettings}>
          {saving ? 'Saving...' : 'Save'}
        </button>

        <button onClick={onClose}>
          Cancel
        </button>

      </div>
    </div>
  )
}

export default SettingsModal

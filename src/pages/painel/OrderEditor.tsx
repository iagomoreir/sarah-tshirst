import { useState } from 'react'
import { motion } from 'motion/react'
import { FloppyDisk, X } from '@phosphor-icons/react'
import { supabase } from '../../lib/supabase'
import { formatMoney } from '../../lib/format'
import { emptyLine, lineErrors, toPayload, totals, type Catalog, type SheetLine } from '../../lib/orderSheet'
import { useCatalog } from '../../lib/useCatalog'
import type { Order } from '../../lib/types'
import { OrderSheet } from '../../components/OrderSheet'
import { ease } from '../../components/ease'

/** Linhas gravadas → linhas editáveis do bon de commande */
function toSheet(order: Order, catalog: Catalog): SheetLine[] {
  return order.order_items.map((i) =>
    emptyLine(catalog, {
      grade: i.grade,
      person_name: i.person_name,
      product_id: i.product_id ?? undefined,
      technique: i.technique,
      size: i.size,
      color: i.color,
      quantity: i.quantity,
      remarks: i.remarks,
      options: Object.fromEntries(i.options.map((o) => [o.code, { on: true, detail: o.detail }])),
    }),
  )
}

/** Modificar o devis quando o cliente muda cor, nome, tamanho, quantidade... */
export function OrderEditor({ order, onClose, onSaved }: { order: Order; onClose: () => void; onSaved: (message: string) => void }) {
  const { catalog, loading } = useCatalog()
  return (
    <motion.div className="overlay editor-overlay" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose}>
      <motion.aside
        className="drawer glass extra-wide"
        initial={{ x: '100%' }}
        animate={{ x: 0 }}
        exit={{ x: '100%' }}
        transition={{ duration: 0.5, ease }}
        onClick={(e) => e.stopPropagation()}
        role="dialog"
        aria-modal="true"
        aria-label={`Modifier le devis ${order.number}`}
      >
        <header className="drawer-head">
          <h2>Modifier n° {order.number}</h2>
          <button className="icon-button" onClick={onClose} aria-label="Fermer">
            <X size={20} weight="light" />
          </button>
        </header>
        {loading ? <div className="sk sheet-sk" aria-hidden /> : <EditorBody order={order} catalog={catalog} onClose={onClose} onSaved={onSaved} />}
      </motion.aside>
    </motion.div>
  )
}

function EditorBody({ order, catalog, onClose, onSaved }: { order: Order; catalog: Catalog; onClose: () => void; onSaved: (message: string) => void }) {
  const [lines, setLines] = useState<SheetLine[]>(() => toSheet(order, catalog))
  const [tried, setTried] = useState(false)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const missing = order.order_items.filter((i) => !catalog.products.some((p) => p.id === i.product_id))
  const filled = lines.filter((l) => l.quantity > 0)
  const after = totals(filled, catalog)
  const isDevis = order.status === 'devis'

  async function save() {
    setTried(true)
    setError(null)
    if (filled.length === 0) return setError('Ajoutez au moins une ligne.')
    const bad = filled.findIndex((l) => lineErrors(l, catalog).length > 0)
    if (bad >= 0) return setError(`Ligne ${lines.indexOf(filled[bad]) + 1} incomplète.`)
    const warning = isDevis
      ? 'Enregistrer les modifications ? Le prix devra être revalidé : un nouveau contrat sera à faire signer au client.'
      : 'Enregistrer les modifications ? La commande repassera en devis : le client devra signer le nouveau contrat, puis elle redeviendra une commande.'
    if (!confirm(warning)) return
    setSaving(true)
    const { error: rpcError } = await supabase.rpc('update_order_lines', { p_order: order.id, p_lines: toPayload(filled, catalog) })
    setSaving(false)
    if (rpcError) {
      setError(rpcError.message?.startsWith('Ligne') || rpcError.message?.startsWith('Une commande') ? rpcError.message : 'Enregistrement impossible. Réessayez dans un instant.')
      return
    }
    onSaved(
      isDevis
        ? `Devis n° ${order.number} modifié. Générez le nouveau contrat pour le client.`
        : `La commande n° ${order.number} est repassée en devis. Générez le nouveau contrat pour le client.`,
    )
  }

  return (
    <div className="detail editor">
      {missing.length > 0 && (
        <p className="notice error">
          Modèle retiré du catalogue : {[...new Set(missing.map((i) => i.product_name))].join(', ')}. Choisissez un autre modèle pour ces lignes.
        </p>
      )}
      <p className="muted small">
        Modifiez les lignes comme dans le bon de commande (couleur, nom, taille, quantité, options). Les prix sont recalculés à l’enregistrement.
      </p>
      <OrderSheet catalog={catalog} lines={lines} onChange={setLines} showErrors={tried} />
      <div className="editor-bar">
        <p className="small">
          Avant : <strong>{formatMoney(order.total_cents)}</strong> ({order.pieces} pièce(s)) · Après : <strong>{formatMoney(after.cents)}</strong> ({after.pieces} pièce(s))
        </p>
        {error && <p className="field-error" role="alert">{error}</p>}
        <div className="contrat-actions">
          <button className="chip-button accent" onClick={save} disabled={saving}>
            <FloppyDisk size={16} weight="bold" /> {saving ? 'Enregistrement...' : 'Enregistrer les modifications'}
          </button>
          <button className="chip-button" onClick={onClose} disabled={saving}>
            Annuler
          </button>
        </div>
      </div>
    </div>
  )
}

import React, { useState } from 'react';
import { motion } from 'motion/react';
import { ChevronLeft, LogIn, LogOut, Loader2, Trash2, Database, AlertTriangle } from 'lucide-react';
import PageHeader from './PageHeader';
import { api } from '../lib/api';

export default function DataManager({ onClose }: { onClose: () => void }) {
  const [exporting, setExporting] = useState(false);
  const [importing, setImporting] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const fileInputRef = React.useRef<HTMLInputElement>(null);

  const handleExportData = async () => {
    setExporting(true);
    try {
      const data = await api.exportData();
      const blob = new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `mytv-backup-${new Date().toISOString().split('T')[0]}.json`;
      a.click();
      URL.revokeObjectURL(url);
    } catch (e: any) {
      alert("Failed to export data: " + e.message);
    } finally {
      setExporting(false);
    }
  };

  const handleImportData = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;

    const reader = new FileReader();
    reader.onload = async (e) => {
      try {
        setImporting(true);
        const data = JSON.parse(e.target?.result as string);
        const res = await api.importData(data);
        if (res.success) {
          alert(`Successfully imported shows! Updating UI...`);
          window.dispatchEvent(new CustomEvent('mytv-hard-refresh'));
        } else {
           alert("Import failed: " + (res.error || "Unknown error"));
        }
      } catch (err: any) {
        alert("Failed to parse or import backup file: " + err.message);
      } finally {
        setImporting(false);
        if (fileInputRef.current) {
          fileInputRef.current.value = '';
        }
      }
    };
    reader.readAsText(file);
  };

  const handleClearData = async () => {
    if (!confirmDelete) {
      setConfirmDelete(true);
      setTimeout(() => setConfirmDelete(false), 3000);
      return;
    }

    setDeleting(true);
    try {
      await api.clearData();
      // Wait briefly, then reload
      setTimeout(() => window.dispatchEvent(new CustomEvent('mytv-hard-refresh')), 500);
    } catch (e: any) {
      alert("Failed to clear data: " + e.message);
      setDeleting(false);
    }
  };

  return (
    <div className="fixed inset-0 z-[80] bg-zinc-50 dark:bg-zinc-950 flex flex-col">
      <PageHeader 
        className="h-[64px] px-4 border-b border-zinc-100 dark:border-zinc-900 bg-white dark:bg-zinc-950 sticky top-0 z-40 mb-0 pt-3"
        hideProfile
        leftContent={
          <button 
            onClick={onClose}
            className="p-2 -ml-2 text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors mt-0.5"
          >
            <ChevronLeft size={24} />
          </button>
        }
        title="Manage Data"
        subtitle="Import, export, or delete your data"
      />

      <div className="flex-1 p-6 space-y-8 overflow-y-auto">
        <section>
          <div className="flex items-center gap-3 mb-4">
            <div className="p-2 bg-indigo-50 dark:bg-indigo-950 text-indigo-600 rounded-lg">
              <Database size={20} />
            </div>
            <h2 className="text-sm font-bold text-zinc-800 dark:text-zinc-200">Import & Export</h2>
          </div>
          <p className="text-sm text-zinc-500 mb-6 leading-relaxed">
            Backup the entire MyTV database including shows, sources, and preferences, or restore from a previous backup.
          </p>
          
          <div className="flex flex-col gap-3">
            <button 
              onClick={handleExportData}
              disabled={exporting}
              className="w-full flex items-center justify-center gap-2 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors disabled:opacity-50"
            >
              {exporting ? <Loader2 className="animate-spin" size={18} /> : <div className="rotate-90"><LogIn size={18} /></div>}
              Export Backup File
            </button>
            
            <button 
              onClick={() => fileInputRef.current?.click()}
              disabled={importing}
              className="w-full flex items-center justify-center gap-2 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors disabled:opacity-50"
            >
              {importing ? <Loader2 className="animate-spin" size={18} /> : <div className="-rotate-90"><LogIn size={18} /></div>}
              Import Backup File
            </button>
            <input 
              type="file" 
              ref={fileInputRef} 
              className="hidden" 
              accept=".json" 
              onChange={handleImportData}
            />
          </div>
        </section>

        <hr className="border-zinc-200 dark:border-zinc-800" />

        <section>
          <div className="flex items-center gap-3 mb-4">
            <div className="p-2 bg-red-50 dark:bg-red-950 text-red-600 rounded-lg">
              <AlertTriangle size={20} />
            </div>
            <h2 className="text-sm font-bold text-red-600 dark:text-red-400">Danger Zone</h2>
          </div>
          <p className="text-sm text-zinc-500 mb-6 leading-relaxed">
            Permanently delete all of your user data. This action cannot be undone unless you have an exported backup.
          </p>
          
          <button 
            onClick={handleClearData}
            disabled={deleting}
            className={`w-full flex items-center justify-center gap-2 py-4 rounded-2xl font-bold transition-all disabled:opacity-50 ${
              confirmDelete 
                ? "bg-red-600 text-white border border-red-600" 
                : "bg-red-50 dark:bg-red-950/30 border border-red-200 dark:border-red-900 text-red-600 dark:text-red-400 hover:bg-red-100 dark:hover:bg-red-950/50"
            }`}
          >
            {deleting ? <Loader2 className="animate-spin" size={18} /> : <Trash2 size={18} />}
            {confirmDelete ? "Tap again to confirm" : "Delete All My Data"}
          </button>
        </section>
      </div>
    </div>
  );
}

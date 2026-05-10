/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState } from 'react';
import { ChevronLeft, LogIn, LogOut, Loader2, Trash2, Database, AlertTriangle, Download, Share2 } from 'lucide-react';
import PageHeader from './PageHeader';
import { api } from '../lib/api';
import { useAuth } from '../lib/AuthContext';
import { useToast } from '../lib/ToastContext';
import { ContactSheet } from './ContactSheet';
import { parseImportBundle } from '../lib/bundleUtils';

export default function DataManager({ onClose }: { onClose: () => void }) {
  const { activeProfile } = useAuth();
  const toast = useToast();
  const [exporting, setExporting] = useState(false);
  const [importing, setImporting] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [showContacts, setShowContacts] = useState(false);
  const [contactAddContext, setContactAddContext] = useState<{name: string, profileId: string, secret?: string} | undefined>(undefined);
  const fileInputRef = React.useRef<HTMLInputElement>(null);

  const [exportStrategyModal, setExportStrategyModal] = useState(false);
  const [exportStrategy, setExportStrategy] = useState<'all' | 'shows' | 'recommendations'>('all');

  const executeExport = async () => {
    setExporting(true);
    setExportStrategyModal(false);
    try {
      let data;
      let filename;
      
      if (exportStrategy === 'recommendations') {
        const mySecret = localStorage.getItem(`mytv_secret_${activeProfile?.id}`) || '';
        data = await api.exportRecommendations(mySecret);
        filename = `mytv-recommendations-${new Date().toISOString().split('T')[0]}.json`;
      } else {
        data = await api.exportData(exportStrategy);
        filename = `mytv-backup-${exportStrategy}-${new Date().toISOString().split('T')[0]}.json`;
      }

      const jsonStr = JSON.stringify(data, null, 2).replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
      const blob = new Blob([jsonStr], { type: 'application/json' });
      const file = new File([blob], filename, { type: 'application/json' });

      if (navigator.canShare && navigator.canShare({ files: [file] })) {
        try {
          await navigator.share({
            title: 'MyTV Export',
            files: [file]
          });
          return;
        } catch (err: any) {
          if (err.name === 'AbortError') return;
          console.error("Error sharing, falling back to download", err);
        }
      }

      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = filename;
      a.click();
      URL.revokeObjectURL(url);
    } catch (e: any) {
      toast.error("Failed to export data: " + e.message);
    } finally {
      setExporting(false);
    }
  };

  const [parsedData, setParsedData] = useState<any>(null);
  const [importStrategyModal, setImportStrategyModal] = useState(false);
  const [importStrategy, setImportStrategy] = useState<'replace' | 'additive' | 'recommendations'>('additive');
  const [importRecommenderName, setImportRecommenderName] = useState<string>('');

  const handleImportData = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;

    const reader = new FileReader();
    reader.onload = async (e) => {
      try {
        const textData = e.target?.result as string;
        const data = parseImportBundle(textData);
        if (!data) {
          throw new Error("Invalid file format. Could not parse MyTV Bundle or JSON.");
        }
        
        if (data.type === 'mytv-friend-invite') {
          // This is simply a friend invite, not a recommendation file.
          setContactAddContext({
             name: data.name || '',
             profileId: data.profileId || '',
             secret: data.secret || ''
          });
          setShowContacts(true);
        } else if (data.type === 'mytv-recommendations-file' || data.v === 1) { // v===1 is legacy bundle check
          // Recommendation files are no longer supported in this component
          toast.error("Recommendation files are now handled on the Recommendations page.");
        } else if (data.type === 'mytv-backup-shows' || data.type === 'mytv-backup-all') {
          const typeStr = data.type === 'mytv-backup-all' ? 'complete backup' : 'shows-only backup';
          if (confirm(`Do you want to import a ${typeStr}?`)) {
              setParsedData(data);
              setImportStrategyModal(true);
          }
        } else {
          // Legacy or un-typed fallback
          setParsedData(data);
          setImportStrategyModal(true);
        }
      } catch (err: any) {
        toast.error("Failed to parse file: " + err.message);
      } finally {
        if (fileInputRef.current) {
          fileInputRef.current.value = '';
        }
      }
    };
    reader.readAsText(file);
  };

  const executeImport = async () => {
    if (!parsedData) return;
    setImporting(true);
    setImportStrategyModal(false);
    
    try {
      const payload = {
        ...parsedData,
        strategy: importStrategy,
        recommenderName: importRecommenderName || 'Imported Data'
      };
      
      const res = await api.importData(payload);
      if (res.success) {
        toast.success(`Successfully imported shows! Updating UI...`);
        window.dispatchEvent(new CustomEvent('mytv-hard-refresh'));
      } else {
         toast.error("Import failed: " + (res.error || "Unknown error"));
      }
    } catch (err: any) {
      toast.error("Failed to import file: " + err.message);
    } finally {
      setImporting(false);
      setParsedData(null);
    }
  };

  const handleClearData = async (e?: React.MouseEvent | React.TouchEvent) => {
    if (e) e.stopPropagation();
    
    if (!confirmDelete) {
      setConfirmDelete(true);
      return;
    }

    setDeleting(true);
    try {
      await api.clearData();
      // Wait briefly, then reload
      setTimeout(() => window.dispatchEvent(new CustomEvent('mytv-hard-refresh')), 500);
    } catch (err: any) {
      toast.error("Failed to clear data: " + err.message);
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
              onClick={() => setExportStrategyModal(true)}
              disabled={exporting}
              className="w-full flex items-center justify-center gap-2 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors disabled:opacity-50"
            >
              {exporting ? <Loader2 className="animate-spin" size={18} /> : <div className="rotate-90"><LogIn size={18} /></div>}
              Export Data
            </button>
            
            <button 
              onClick={() => fileInputRef.current?.click()}
              disabled={importing}
              className="w-full flex items-center justify-center gap-2 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors disabled:opacity-50"
            >
              {importing ? (
                <Loader2 className="animate-spin" size={18} />
              ) : (
                <div className="relative -rotate-90">
                  <LogIn size={18} />
                </div>
              )}
              Import Data
            </button>
            <input
              id="data-manager-import-file"
              name="data-manager-import-file"
              aria-label="Choose backup file to import"
              type="file"
              ref={fileInputRef}
              className="hidden"
              accept=".json"
              onChange={handleImportData}
            />
          </div>
        </section>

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

      {importStrategyModal && (
        <div className="fixed inset-0 z-[90] bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
          <div className="bg-white dark:bg-zinc-900 rounded-3xl max-w-md w-full shadow-2xl overflow-hidden animate-in fade-in zoom-in-95 duration-200">
            <div className="p-6">
              <h3 className="text-xl font-black text-zinc-900 dark:text-zinc-100 mb-2">Import Strategy</h3>
              <p className="text-sm text-zinc-500 mb-6">You are about to import <span className="font-bold text-indigo-600 dark:text-indigo-400">{parsedData?.shows?.length || 0}</span> shows. How would you like to handle this data?</p>
              
              <div className="space-y-3">
                <label className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${importStrategy === 'replace' ? 'border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10' : 'border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50'}`}>
                  <input type="radio" name="strategy" value="replace" checked={importStrategy === 'replace'} onChange={() => setImportStrategy('replace')} className="mt-1" />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">Replace (Erase & Import)</div>
                    <div className="text-xs text-zinc-500 mt-1">Erase existing show data and use the backup as the source of truth.</div>
                  </div>
                </label>
                
                <label className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${importStrategy === 'additive' ? 'border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10' : 'border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50'}`}>
                  <input type="radio" name="strategy" value="additive" checked={importStrategy === 'additive'} onChange={() => setImportStrategy('additive')} className="mt-1" />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">Merge & Update</div>
                    <div className="text-xs text-zinc-500 mt-1">Add shows missing from your library. Update existing shows if the backup has more recent watch progress.</div>
                  </div>
                </label>
                
                <label className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${importStrategy === 'recommendations' ? 'border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10' : 'border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50'}`}>
                  <input type="radio" name="strategy" value="recommendations" checked={importStrategy === 'recommendations'} onChange={() => setImportStrategy('recommendations')} className="mt-1" />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">Import as Recommendations</div>
                    <div className="text-xs text-zinc-500 mt-1">Import shows that don't match your library as recommendations.</div>
                  </div>
                </label>
              </div>

              {importStrategy === 'recommendations' && (
                <div className="mt-4">
                  <label htmlFor="data-manager-recommender-name" className="block text-xs font-bold text-zinc-700 dark:text-zinc-300 mb-2 uppercase tracking-wider">
                    Recommender Name <span className="text-zinc-400 font-normal opacity-70">(Optional)</span>
                  </label>
                  <input
                    id="data-manager-recommender-name"
                    name="data-manager-recommender-name"
                    type="text"
                    value={importRecommenderName}
                    onChange={(e) => setImportRecommenderName(e.target.value)}
                    placeholder="e.g. Backup, John Doe"
                    className="w-full bg-zinc-100 dark:bg-zinc-800 text-zinc-900 dark:text-zinc-100 placeholder-zinc-400 dark:placeholder-zinc-500 rounded-xl px-4 py-3 outline-none focus:ring-2 focus:ring-indigo-500 transition-all font-medium text-sm"
                  />
                </div>
              )}
            </div>
            <div className="p-4 bg-zinc-50 dark:bg-zinc-800/50 flex justify-end gap-3 rounded-b-3xl border-t border-zinc-100 dark:border-zinc-800">
              <button 
                onClick={() => setImportStrategyModal(false)}
                className="px-5 py-2.5 rounded-xl font-bold text-zinc-600 dark:text-zinc-400 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
              >
                Cancel
              </button>
              <button 
                onClick={executeImport}
                disabled={importing}
                className="px-5 py-2.5 rounded-xl font-bold bg-indigo-600 hover:bg-indigo-700 text-white shadow-sm transition-all disabled:opacity-50 flex items-center gap-2"
              >
                {importing && <Loader2 className="animate-spin" size={16} />}
                Import Now
              </button>
            </div>
          </div>
        </div>
      )}

      {exportStrategyModal && (
        <div className="fixed inset-0 z-[90] bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
          <div className="bg-white dark:bg-zinc-900 rounded-3xl max-w-md w-full shadow-2xl overflow-hidden animate-in fade-in zoom-in-95 duration-200">
            <div className="p-6">
              <h3 className="text-xl font-black text-zinc-900 dark:text-zinc-100 mb-2">Export Options</h3>
              <p className="text-sm text-zinc-500 mb-6">Choose what data you'd like to export.</p>
              
              <div className="space-y-3">
                <label className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${exportStrategy === 'all' ? 'border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10' : 'border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50'}`}>
                  <input type="radio" name="exportStrategy" value="all" checked={exportStrategy === 'all'} onChange={() => setExportStrategy('all')} className="mt-1" />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">Complete Backup</div>
                    <div className="text-xs text-zinc-500 mt-1">Export everything including shows, profiles, streaming sources, and friends. Ideal for moving to a new device or cloud storage.</div>
                  </div>
                </label>
                
                <label className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${exportStrategy === 'shows' ? 'border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10' : 'border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50'}`}>
                  <input type="radio" name="exportStrategy" value="shows" checked={exportStrategy === 'shows'} onChange={() => setExportStrategy('shows')} className="mt-1" />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">Shows-Only Backup</div>
                    <div className="text-xs text-zinc-500 mt-1">Export only your show data. Import will keep local profiles and streaming sources intact.</div>
                  </div>
                </label>
                
                <label className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${exportStrategy === 'recommendations' ? 'border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10' : 'border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50'}`}>
                  <input type="radio" name="exportStrategy" value="recommendations" checked={exportStrategy === 'recommendations'} onChange={() => setExportStrategy('recommendations')} className="mt-1" />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">Export as Recommendations</div>
                    <div className="text-xs text-zinc-500 mt-1">Export an encrypted bundle of your shows, which you can share directly with friends in your Friend Network!</div>
                  </div>
                </label>
              </div>
            </div>
            <div className="p-4 bg-zinc-50 dark:bg-zinc-800/50 flex justify-end gap-3 rounded-b-3xl border-t border-zinc-100 dark:border-zinc-800">
              <button 
                onClick={() => setExportStrategyModal(false)}
                className="px-5 py-2.5 rounded-xl font-bold text-zinc-600 dark:text-zinc-400 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
              >
                Cancel
              </button>
              <button 
                onClick={executeExport}
                disabled={exporting}
                className="px-5 py-2.5 rounded-xl font-bold bg-indigo-600 hover:bg-indigo-700 text-white shadow-sm transition-all disabled:opacity-50 flex items-center gap-2"
              >
                {exporting && <Loader2 className="animate-spin" size={16} />}
                Export Now
              </button>
            </div>
          </div>
        </div>
      )}
      <ContactSheet 
        isOpen={showContacts} 
        onClose={() => setShowContacts(false)} 
        initialAddContext={contactAddContext}
      />
    </div>
  );
}

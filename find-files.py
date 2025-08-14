import os
import json
import argparse
import signal
import time
from tqdm import tqdm

# Global flag for interruption handling
interrupt_received = False

def signal_handler(sig, frame):
    global interrupt_received
    interrupt_received = True
    print("\nInterrupt received. Finishing current snapshot and saving state...")

def atomic_write_json(data, filename):
    """Write JSON data to a file atomically to prevent corruption"""
    temp_file = filename + '.tmp'
    with open(temp_file, 'w') as f:
        json.dump(data, f, indent=2)
    os.replace(temp_file, filename)

def load_state(state_file, filenames):
    """Load existing state if available"""
    if os.path.exists(state_file):
        try:
            with open(state_file, 'r') as f:
                state = json.load(f)
            # Initialize found_files with empty lists for all files
            found_files = {file: [] for file in filenames}
            # Update with state data
            for file, paths in state.get("found_files", {}).items():
                if file in found_files:
                    # Keep up to 10 paths from state
                    found_files[file] = paths[:10]
            return {
                "last_processed_snapshot": state.get("last_processed_snapshot"),
                "found_files": found_files,
                "start_time": state.get("start_time", time.time())
            }
        except (json.JSONDecodeError, KeyError):
            print(f"Warning: State file {state_file} is corrupted. Starting fresh.")
    
    return {
        "last_processed_snapshot": None,
        "found_files": {file: [] for file in filenames},
        "start_time": time.time()
    }

def save_state(state, state_file):
    """Save current state atomically with backup"""
    # Create a safe copy of state to save
    state_to_save = {
        "last_processed_snapshot": state["last_processed_snapshot"],
        "found_files": {k: v for k, v in state["found_files"].items() if v},
        "start_time": state["start_time"]
    }
    
    # Save main state file
    atomic_write_json(state_to_save, state_file)
    
    # Create backup copy
    backup_file = state_file + '.bak'
    atomic_write_json(state_to_save, backup_file)

def find_files_in_snapshots(repo_path, filenames, state_file, output_file):
    """Search for files in restic snapshots with progress tracking and state management"""
    # Register signal handler
    signal.signal(signal.SIGINT, signal_handler)
    
    # Load state and initialize
    state = load_state(state_file, filenames)
    found_files = state["found_files"]
    start_time = state["start_time"]
    
    # Calculate remaining files (those with no copies found)
    remaining_files = [file for file, paths in found_files.items() if not paths]
    total_files = len(filenames)
    
    # Get all snapshot directories
    snapshots_dir = os.path.join(repo_path, 'snapshots')
    if not os.path.exists(snapshots_dir):
        raise FileNotFoundError(f"Snapshots directory not found: {snapshots_dir}")
    
    all_snapshots = sorted([d for d in os.listdir(snapshots_dir) 
                          if os.path.isdir(os.path.join(snapshots_dir, d))])
    
    # Determine starting point
    start_index = 0
    if state["last_processed_snapshot"]:
        try:
            start_index = all_snapshots.index(state["last_processed_snapshot"]) + 1
        except ValueError:
            print("Warning: Last processed snapshot not found. Starting from beginning.")
    
    # Setup progress bar
    progress = tqdm(
        total=len(all_snapshots),
        initial=start_index,
        unit='snapshot',
        desc='Searching Snapshots',
        bar_format='{l_bar}{bar}| {n_fmt}/{total_fmt} Snapshots [{elapsed}<{remaining}, {rate_fmt}{postfix}]'
    )
    
    # Process snapshots
    for i in range(start_index, len(all_snapshots)):
        if interrupt_received:
            break
            
        snapshot_id = all_snapshots[i]
        snapshot_path = os.path.join(snapshots_dir, snapshot_id)
        snapshot_found = 0
        
        # Walk through the snapshot directory
        for root, _, files in os.walk(snapshot_path):
            if interrupt_received:
                break
                
            for file in files:
                if file in filenames:
                    # Only process if we need to find this file
                    if file in remaining_files or len(found_files[file]) < 10:
                        full_path = os.path.join(root, file)
                        
                        # Add path if not already recorded (and we have space)
                        if full_path not in found_files[file] and len(found_files[file]) < 10:
                            found_files[file].append(full_path)
                            snapshot_found += 1
                            
                            # Update remaining files list if first copy found
                            if file in remaining_files and found_files[file]:
                                remaining_files.remove(file)
        
        # Update state after processing each snapshot
        state = {
            "last_processed_snapshot": snapshot_id,
            "found_files": found_files,
            "start_time": start_time
        }
        save_state(state, state_file)
        
        # Update progress
        found_count = total_files - len(remaining_files)
        progress.set_postfix({
            'Found': f'{found_count}/{total_files} files',
            'Remaining': len(remaining_files),
            'Last': snapshot_id[:8] + '...'
        })
        progress.update(1)
        
        # Check if all files have at least one copy
        if not remaining_files:
            progress.close()
            print("\nAll files found! Stopping search.")
            break
    
    # Final state update if interrupted
    if interrupt_received:
        state = {
            "last_processed_snapshot": all_snapshots[i] if i < len(all_snapshots) else state["last_processed_snapshot"],
            "found_files": found_files,
            "start_time": start_time
        }
        save_state(state, state_file)
    
    # Save final results
    atomic_write_json(found_files, output_file)
    
    # Print summary
    print("\n" + "="*50)
    print("Search Summary:")
    print(f"Processed Snapshots: {progress.n}/{len(all_snapshots)}")
    print(f"Total Copies Found: {sum(len(paths) for paths in found_files.values())}")
    print(f"Files with at least one copy: {total_files - len(remaining_files)}/{total_files}")
    print(f"Still Missing: {len(remaining_files)} files")
    
    if remaining_files:
        print("\nMissing Files:")
        for i, file in enumerate(remaining_files[:5]):
            print(f"  {i+1}. {file}")
        if len(remaining_files) > 5:
            print(f"  ... and {len(remaining_files) - 5} more")
    
    print(f"\nResults saved to: {output_file}")
    if interrupt_received:
        print(f"State saved to: {state_file} (resume with same command)")

def main():
    parser = argparse.ArgumentParser(description='Find missing files in restic repository snapshots')
    parser.add_argument('--input-json', required=True, help='JSON file with missing filenames')
    parser.add_argument('--repo-path', required=True, help='Path to mounted restic repository')
    parser.add_argument('--state-file', default='search_state.json', help='File to store search progress')
    parser.add_argument('--output', default='found_files.json', help='Output JSON file with found paths')
    
    args = parser.parse_args()
    
    # Load filenames to search for
    with open(args.input_json, 'r') as f:
        filenames = json.load(f)
    
    if not filenames:
        print("No files to search for. Exiting.")
        return
    
    print(f"Starting search for {len(filenames)} files in repository: {args.repo_path}")
    print(f"State will be saved to: {args.state_file}")
    print(f"Results will be saved to: {args.output}")
    print("Press Ctrl+C to pause and save progress\n")
    
    # Execute search
    find_files_in_snapshots(
        repo_path=args.repo_path,
        filenames=set(filenames),
        state_file=args.state_file,
        output_file=args.output
    )

if __name__ == '__main__':
    main()
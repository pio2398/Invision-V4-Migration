import sys
import json
import re

def extract_missing_files(input_stream):
    """Extract missing filenames from log lines containing 'File not found:'"""
    pattern = r"File not found:\s*(\S+)"
    filenames = []
    
    for line in input_stream:
        match = re.search(pattern, line)
        if match:
            path = match.group(1).strip()
            if path:
                filename = path.split('/')[-1]
                filenames.append(filename)
                
    return filenames

def main():
    # Determine input source
    input_stream = sys.stdin
    input_file = None
    
    if len(sys.argv) > 1:
        input_file = sys.argv[1]
        input_stream = open(input_file, 'r')
    
    # Extract missing filenames
    missing_files = extract_missing_files(input_stream)
    
    # Close input file if we opened it
    if input_file:
        input_stream.close()
    
    # Determine output filename
    output_file = "missing_files.json"
    if len(sys.argv) > 2:
        output_file = sys.argv[2]
    
    # Save results to JSON file
    with open(output_file, 'w') as json_file:
        json.dump(missing_files, json_file, indent=2)
    
    print(f"Extracted {len(missing_files)} missing filenames to {output_file}")

if __name__ == "__main__":
    main()
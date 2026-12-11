import Image from "next/image";
import type { SubmissionPhoto } from "@/lib/types";

export function SubmissionPhotos({ photos }: { photos: SubmissionPhoto[] }) {
  if (!photos.length) return null;
  return (
    <section className="submission-photos" aria-label="Submitted photos">
      {photos.map((photo) => (
        <figure key={photo.label}>
          {photo.url ? (
            <a href={photo.url} target="_blank" rel="noreferrer">
              <Image src={photo.url} alt={photo.label} width={480} height={640} unoptimized />
            </a>
          ) : (
            <p className="photo-missing">Photo unavailable</p>
          )}
          <figcaption>{photo.label}</figcaption>
        </figure>
      ))}
    </section>
  );
}

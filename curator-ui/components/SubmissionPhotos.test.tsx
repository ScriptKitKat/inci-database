import "@testing-library/jest-dom/vitest";
import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, expect, it } from "vitest";
import { SubmissionPhotos } from "./SubmissionPhotos";
import { SubmissionSourceBadge } from "./SubmissionSourceBadge";

afterEach(cleanup);

it("badges only scan submissions", () => {
  const { rerender } = render(<SubmissionSourceBadge source="scan" />);
  expect(screen.getByText("From scan")).toBeInTheDocument();
  rerender(<SubmissionSourceBadge source="search" />);
  expect(screen.queryByText("From scan")).not.toBeInTheDocument();
  rerender(<SubmissionSourceBadge source={null} />);
  expect(screen.queryByText("From scan")).not.toBeInTheDocument();
});

it("shows each signed photo linked to its full-size image", () => {
  render(<SubmissionPhotos photos={[
    { label: "Ingredient label", url: "https://signed.test/label.jpg?token=a" },
    { label: "Front of pack", url: "https://signed.test/front.jpg?token=b" },
  ]} />);
  expect(screen.getByRole("img", { name: "Ingredient label" })).toHaveAttribute("src", "https://signed.test/label.jpg?token=a");
  expect(screen.getByRole("img", { name: "Front of pack" }).closest("a")).toHaveAttribute("href", "https://signed.test/front.jpg?token=b");
  expect(screen.getByText("Ingredient label", { selector: "figcaption" })).toBeInTheDocument();
});

it("says when a photo cannot be shown", () => {
  render(<SubmissionPhotos photos={[
    { label: "Ingredient label", url: "https://signed.test/label.jpg" },
    { label: "Front of pack", url: null },
  ]} />);
  expect(screen.getByText("Photo unavailable")).toBeInTheDocument();
  expect(screen.queryByRole("img", { name: "Front of pack" })).not.toBeInTheDocument();
});

it("renders nothing for submissions without photos", () => {
  const { container } = render(<SubmissionPhotos photos={[]} />);
  expect(container).toBeEmptyDOMElement();
});
